import customtkinter as ctk
from tkinter import messagebox
import requests
import json
import html as _html
import tempfile
from pathlib import Path
import webbrowser
import threading
import os
from datetime import datetime, timezone, timedelta

# ---------------------------------------------------------------------------
# SİSTEM SABİTLERİ (BULUT KÖPRÜSÜ)
# ---------------------------------------------------------------------------
WEBHOOK_URL = os.environ.get(
    "BALSUYU_WEBHOOK_URL",
    "https://script.google.com/macros/s/AKfycbxW2SBjMD8KZ3NnjyMr_SdgHd1FEQyvsPMUBg4umDE51qRBAiiisa4lS2QURl3K86Y0/exec",
)
EXCEL_URL = "https://docs.google.com/spreadsheets/d/1_aBRUYObM5gMUrPTKhnegPquw2UwanFGY-9l8sGXIyE/export?format=xlsx"

YONETICI_ROLLERI = [
    "Okul Müdürü",
    "Müdür Yardımcısı",
    "Sistem Yöneticisi (Arslanoğlu)",
]

VARSAYILAN_SAAT_AYARLARI = {
    "sabahBinisBas": "06:30",
    "sabahBinisBit": "07:30",
    "sabahInisBas": "07:30",
    "sabahInisBit": "08:00",
    "pztAksamBas": "17:00",
    "digerAksamBas": "15:00",
    "aksamBit": "18:00",
    "haftaSonuKapali": True,
    "bildirimSabah": "07:00",
    "bildirimNobetci": "07:00",
    "bildirimPztAksam": "17:00",
    "bildirimSaliAksam": "16:00",
    "bildirimDigerAksam": "15:20",
    "bildirimAksamInis": "18:00",
}

AY_ADLARI = [
    "01 - Ocak",
    "02 - Şubat",
    "03 - Mart",
    "04 - Nisan",
    "05 - Mayıs",
    "06 - Haziran",
    "07 - Temmuz",
    "08 - Ağustos",
    "09 - Eylül",
    "10 - Ekim",
    "11 - Kasım",
    "12 - Aralık",
]

TR_TZ = timezone(timedelta(hours=3))

ctk.set_appearance_mode("Light")
ctk.set_default_color_theme("blue")


def normalize_plaka(s):
    return "".join((s or "").split()).upper()


def saat_dakikaya(saat_str, varsayilan):
    try:
        parca = str(saat_str or "").strip().split(":")
        if len(parca) == 2:
            h, d = int(parca[0]), int(parca[1])
            if 0 <= h <= 23 and 0 <= d <= 59:
                return h * 60 + d
    except Exception:
        pass
    return varsayilan


def ogrenci_saat_durumu_tr(ayar=None):
    a = dict(VARSAYILAN_SAAT_AYARLARI)
    if isinstance(ayar, dict):
        for k in VARSAYILAN_SAAT_AYARLARI:
            if k in ayar and ayar[k] not in (None, ""):
                a[k] = ayar[k]

    simdi = datetime.now(TR_TZ)
    gun = simdi.weekday()  # 0=Pzt ... 5=Cmt, 6=Paz
    saat_str = simdi.strftime("%H:%M")
    top_dak = simdi.hour * 60 + simdi.minute

    sb_bas = saat_dakikaya(a["sabahBinisBas"], 390)
    sb_bit = saat_dakikaya(a["sabahBinisBit"], 450)
    si_bas = saat_dakikaya(a["sabahInisBas"], 450)
    si_bit = saat_dakikaya(a["sabahInisBit"], 480)
    ak_bas_str = a["pztAksamBas"] if gun == 0 else a["digerAksamBas"]
    ak_bas = saat_dakikaya(ak_bas_str, 1020 if gun == 0 else 900)
    ak_bit = saat_dakikaya(a["aksamBit"], 1080)

    if a.get("haftaSonuKapali", True) and gun >= 5:
        return (
            f"🔴 Saat {saat_str} • Hafta Sonu — Öğrenci Sistemi Kapalı (Pzt {a['sabahBinisBas']}'da açılır)",
            "#FEE2E2",
            "#991B1B",
        )
    if sb_bas <= top_dak < sb_bit:
        return (
            f"🟢 Saat {saat_str} • Sabah Biniş Aktif ({a['sabahBinisBas']} – {a['sabahBinisBit']})",
            "#DCFCE7",
            "#166534",
        )
    if si_bas <= top_dak < si_bit:
        return (
            f"🔵 Saat {saat_str} • Sabah İniş Aktif ({a['sabahInisBas']} – {a['sabahInisBit']})",
            "#E0F2FE",
            "#075985",
        )
    if ak_bas <= top_dak < ak_bit:
        return (
            f"🟢 Saat {saat_str} • Akşam Biniş / İniş Aktif ({ak_bas_str} – {a['aksamBit']})",
            "#DCFCE7",
            "#166534",
        )
    if si_bit <= top_dak < ak_bas:
        return (
            f"🟠 Saat {saat_str} • Öğrenci Sistemi Kapalı (Akşam {ak_bas_str}'da açılır)",
            "#FEF3C7",
            "#92400E",
        )
    return (
        f"🔴 Saat {saat_str} • Öğrenci Sistemi Kapalı ({a['aksamBit']} – {a['sabahBinisBas']})",
        "#FEE2E2",
        "#991B1B",
    )


def api_post(paket):
    try:
        r = requests.post(
            WEBHOOK_URL,
            data=json.dumps(paket),
            headers={"Content-Type": "text/plain; charset=utf-8"},
            timeout=15,
        )
        if r.status_code == 200:
            try:
                veri = r.json()
                if isinstance(veri, dict):
                    return veri
            except Exception:
                return {
                    "basarili": False,
                    "hata": "Sunucu geçersiz yanıt döndü (Web App dağıtımını kontrol ediniz).",
                }
        return {"basarili": False, "hata": f"Sunucu hatası ({r.status_code})"}
    except Exception:
        return {"basarili": False, "hata": "Bağlantı hatası. İnternetinizi kontrol ediniz."}


def api_get(params):
    try:
        r = requests.get(WEBHOOK_URL, params=params, timeout=15)
        if r.status_code == 200:
            try:
                veri = r.json()
                if isinstance(veri, dict):
                    return veri
            except Exception:
                return {
                    "basarili": False,
                    "hata": "Sunucu geçersiz yanıt döndü (Web App dağıtımını kontrol ediniz).",
                }
        return {"basarili": False, "hata": f"Sunucu hatası ({r.status_code})"}
    except Exception:
        return {"basarili": False, "hata": "Bağlantı hatası. İnternetinizi kontrol ediniz."}


class BalsuyuYonetimApp(ctk.CTk):
    def __init__(self):
        super().__init__()

        self.title("Arslanoğlu Yazılım & Yönetim — Balsuyu MTAL Servis Merkezi")
        self.geometry("1260x820")
        self.configure(fg_color="#0C0A09")
        try:
            import sys
            base_dir = getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__)))
            ico = os.path.join(base_dir, "app_icon.ico")
            if os.name == "nt" and os.path.exists(ico):
                self.iconbitmap(ico)
        except Exception:
            pass

        self.servisler = []
        self.tum_ogrenciler = []
        self.nobetciler = []
        self.saat_ayarlari = dict(VARSAYILAN_SAAT_AYARLARI)
        self.aktif_duyuru = None
        self.aktif_duyurular = []
        self._son_duyuru_liste_imzasi = None
        self._son_duyuru_hedef_secenekleri = []
        self.guvenlik_uyarilari = []

        self.secili_plaka = None
        self.aktif_kullanici = None
        self.token = None
        self.arama_metni = ""

        self.gunluk_durum = {}
        self.susturulan_acil_id = -1
        self.gosterilen_acil_id = -1
        self.aktif_acil_pencere = None
        self._son_guvenlik_sayisi = 0
        self._oto_timer_id = None
        self._cekiliyor = False
        self._islem_yapiliyor = False
        self._son_render_imzasi = None
        self._saat_formu_dolduruldu = False

        self._acilis_ekranini_goster()

    # -----------------------------------------------------------------------
    # 0. ARSLANOĞLU YAZILIM & YÖNETİM — ANİMASYONLU AÇILIŞ EKRANI (SEÇENEK 1)
    # -----------------------------------------------------------------------
    def _acilis_ekranini_goster(self):
        import sys
        self._acilis_cerceve = ctk.CTkFrame(self, fg_color="#0C0A09", corner_radius=0)
        self._acilis_cerceve.pack(fill="both", expand=True)

        merkez = ctk.CTkFrame(self._acilis_cerceve, fg_color="transparent")
        merkez.place(relx=0.5, rely=0.47, anchor="center")

        self._acilis_kutu = ctk.CTkFrame(
            merkez,
            width=196,
            height=196,
            corner_radius=32,
            fg_color="#14110F",
            border_width=3,
            border_color="#D4AF37",
        )
        self._acilis_kutu.pack(pady=(0, 22))
        self._acilis_kutu.pack_propagate(False)

        logo_yuklendi = False
        try:
            from PIL import Image
            base_dir = getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__)))
            adaylar = [
                os.path.join(base_dir, "app_icon.png"),
                os.path.join(os.path.dirname(os.path.abspath(__file__)), "app_icon.png"),
                os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "arslanoglu_logo.jpg"),
            ]
            logo_yolu = next((p for p in adaylar if os.path.exists(p)), None)
            if logo_yolu:
                pil_img = Image.open(logo_yolu).convert("RGBA")
            else:
                import base64 as _b64, io as _io
                ARSLANOGLU_LOGO_B64 = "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"
                pil_img = Image.open(_io.BytesIO(_b64.b64decode(ARSLANOGLU_LOGO_B64))).convert("RGBA")
            self._acilis_logo_img = ctk.CTkImage(light_image=pil_img, dark_image=pil_img, size=(180, 180))
            ctk.CTkLabel(self._acilis_kutu, text="", image=self._acilis_logo_img).pack(expand=True)
            logo_yuklendi = True
        except Exception:
            pass

        if not logo_yuklendi:
            ctk.CTkLabel(
                self._acilis_kutu,
                text="A",
                font=ctk.CTkFont(size=84, weight="bold"),
                text_color="#FDE68A",
            ).pack(expand=True)

        ctk.CTkLabel(
            merkez,
            text="A R S L A N O Ğ L U",
            font=ctk.CTkFont(size=26, weight="bold"),
            text_color="#FDE68A",
        ).pack()
        ctk.CTkLabel(
            merkez,
            text="Y A Z I L I M   &   Y Ö N E T İ M",
            font=ctk.CTkFont(size=14, weight="bold"),
            text_color="#F8FAFC",
        ).pack(pady=(6, 4))
        ctk.CTkLabel(
            merkez,
            text="Akıllı Servis Takip Sistemi",
            font=ctk.CTkFont(size=12),
            text_color="#A8A29E",
        ).pack(pady=(0, 22))

        self._acilis_bar = ctk.CTkProgressBar(
            merkez,
            width=260,
            height=6,
            corner_radius=4,
            fg_color="#292524",
            progress_color="#FACC15",
        )
        self._acilis_bar.set(0.0)
        self._acilis_bar.pack()

        ctk.CTkLabel(
            self._acilis_cerceve,
            text="ARSLANOĞLU GROUP",
            font=ctk.CTkFont(size=11, weight="bold"),
            text_color="#92772C",
        ).place(relx=0.5, rely=0.93, anchor="center")

        self._acilis_adim = 0
        self._acilis_animasyon_ilerlet()

    def _acilis_animasyon_ilerlet(self):
        if not hasattr(self, "_acilis_cerceve") or not self._acilis_cerceve.winfo_exists():
            return
        self._acilis_adim += 1
        toplam = 34  # ~1.7 sn (50ms x 34)
        oran = min(1.0, self._acilis_adim / float(toplam))
        self._acilis_bar.set(oran)

        # Kükreme anı altın çerçeve parlaması (10..22. kareler)
        if 10 <= self._acilis_adim <= 16:
            self._acilis_kutu.configure(border_color="#FEF08A", border_width=4)
        elif 17 <= self._acilis_adim <= 22:
            self._acilis_kutu.configure(border_color="#F59E0B", border_width=3)
        else:
            self._acilis_kutu.configure(border_color="#D4AF37", border_width=3)

        if self._acilis_adim < toplam:
            self.after(50, self._acilis_animasyon_ilerlet)
        else:
            self._acilis_cerceve.destroy()
            self.configure(fg_color="#F8FAFC")
            self.kur_giris_ekrani()

    # -----------------------------------------------------------------------
    # 1. GİRİŞ EKRANI
    # -----------------------------------------------------------------------
    def kur_giris_ekrani(self, uyari_mesaji=""):
        self.giris_cerceve = ctk.CTkFrame(self, fg_color="transparent")
        self.giris_cerceve.pack(fill="both", expand=True)

        kart = ctk.CTkFrame(
            self.giris_cerceve,
            fg_color="#FFFFFF",
            border_color="#CBD5E1",
            border_width=1,
            corner_radius=16,
            width=440,
            height=490,
        )
        kart.place(relx=0.5, rely=0.5, anchor="center")

        ctk.CTkLabel(kart, text="🏛️ MEB", font=ctk.CTkFont(size=24)).pack(pady=(25, 4))
        ctk.CTkLabel(
            kart,
            text="BALSUYU MESLEKİ VE TEKNİK ANADOLU LİSESİ",
            font=ctk.CTkFont(size=14, weight="bold"),
            text_color="#0F766E",
        ).pack()
        ctk.CTkLabel(
            kart,
            text="Kurumsal Yönetim Merkezi Girişi",
            font=ctk.CTkFont(size=12),
            text_color="#64748B",
        ).pack(pady=(2, 20))

        ctk.CTkLabel(
            kart,
            text="Giriş Yapılacak Rol:",
            font=ctk.CTkFont(size=12, weight="bold"),
            text_color="#334155",
        ).pack(anchor="w", padx=45)
        self.combo_rol = ctk.CTkComboBox(
            kart,
            values=YONETICI_ROLLERI,
            width=350,
            height=38,
            fg_color="#F8FAFC",
            border_color="#CBD5E1",
            dropdown_fg_color="#FFFFFF",
        )
        self.combo_rol.set(YONETICI_ROLLERI[0])
        self.combo_rol.pack(pady=(6, 16))

        ctk.CTkLabel(
            kart,
            text="Yönetici Şifreniz:",
            font=ctk.CTkFont(size=12, weight="bold"),
            text_color="#334155",
        ).pack(anchor="w", padx=45)
        self.ent_giris_sifre = ctk.CTkEntry(
            kart,
            width=350,
            height=38,
            show="•",
            placeholder_text="Şifrenizi girin...",
            fg_color="#F8FAFC",
            border_color="#CBD5E1",
        )
        self.ent_giris_sifre.pack(pady=(6, 16))
        self.ent_giris_sifre.bind("<Return>", lambda _e: self.giris_kontrol())

        self.lbl_giris_hata = ctk.CTkLabel(
            kart,
            text=uyari_mesaji,
            font=ctk.CTkFont(size=11),
            text_color="#DC2626",
            wraplength=340,
        )
        self.lbl_giris_hata.pack(pady=(0, 12))

        self.btn_giris_yap = ctk.CTkButton(
            kart,
            text="Giriş Yap ve Paneli Aç 🚀",
            font=ctk.CTkFont(size=13, weight="bold"),
            fg_color="#0F766E",
            hover_color="#115E59",
            text_color="white",
            width=350,
            height=40,
            command=self.giris_kontrol,
        )
        self.btn_giris_yap.pack(pady=(0, 20))

        ctk.CTkLabel(
            kart,
            text="ARSLANOĞLU GROUP • Servis Teknolojileri",
            font=ctk.CTkFont(size=10),
            text_color="#94A3B8",
        ).pack(pady=(0, 15))

    def giris_kontrol(self):
        secili_rol = self.combo_rol.get().strip()
        girilen_sifre = self.ent_giris_sifre.get().strip()
        if not girilen_sifre:
            self.lbl_giris_hata.configure(text="Lütfen yönetici şifrenizi giriniz.")
            return

        self.btn_giris_yap.configure(state="disabled", text="Doğrulanıyor...")
        self.lbl_giris_hata.configure(text="")

        def _giris_istegi():
            res = api_post(
                {
                    "islem": "GIRIS_YAP",
                    "rol": "yonetici",
                    "kullanici": secili_rol,
                    "sifre": girilen_sifre,
                }
            )
            self.after(0, lambda: self._giris_sonucu_isle(secili_rol, res))

        threading.Thread(target=_giris_istegi, daemon=True).start()

    def _giris_sonucu_isle(self, secili_rol, res):
        if not hasattr(self, "giris_cerceve") or not self.giris_cerceve.winfo_exists():
            return

        if res.get("basarili") is True and res.get("token"):
            self.token = str(res["token"])
            self.aktif_kullanici = secili_rol
            self._son_render_imzasi = None
            self._saat_formu_dolduruldu = False
            self.giris_cerceve.destroy()
            self.kur_ana_yonetim_paneli()

            ilk_veri = res.get("veri")
            if isinstance(ilk_veri, dict):
                self._gelen_veriyi_uygula(ilk_veri)
            else:
                self.verileri_cek_arkaplan()
        else:
            self.btn_giris_yap.configure(state="normal", text="Giriş Yap ve Paneli Aç 🚀")
            hata = res.get("hata") or "Hatalı şifre veya bağlantı sorunu! Lütfen tekrar deneyin."
            self.lbl_giris_hata.configure(text=str(hata))

    # -----------------------------------------------------------------------
    # 2. ANA YÖNETİM PANELİ
    # -----------------------------------------------------------------------
    def kur_ana_yonetim_paneli(self):
        # Üst Kurumsal Bar
        self.ust_bar = ctk.CTkFrame(self, fg_color="#0F766E", height=70, corner_radius=0)
        self.ust_bar.pack(fill="x", side="top")

        sol_baslik = ctk.CTkFrame(self.ust_bar, fg_color="transparent")
        sol_baslik.pack(side="left", padx=20, pady=8)

        ctk.CTkLabel(
            sol_baslik,
            text="BALSUYU MESLEKİ VE TEKNİK ANADOLU LİSESİ",
            font=ctk.CTkFont(size=15, weight="bold"),
            text_color="#FFFFFF",
        ).pack(anchor="w")

        ctk.CTkLabel(
            sol_baslik,
            text=f"Yönetici: {self.aktif_kullanici}  •  ARSLANOĞLU GROUP",
            font=ctk.CTkFont(size=11, weight="bold"),
            text_color="#CCFBF1",
        ).pack(anchor="w")

        ctk.CTkButton(
            self.ust_bar,
            text="🔒 Kilitle",
            fg_color="#991B1B",
            hover_color="#7F1D1D",
            text_color="white",
            width=95,
            command=self.ekrani_kilitle,
        ).pack(side="right", padx=(4, 15), pady=18)

        ctk.CTkButton(
            self.ust_bar,
            text="🔄 Yenile",
            fg_color="#14B8A6",
            hover_color="#0D9488",
            text_color="white",
            width=95,
            command=self.verileri_cek_arkaplan,
        ).pack(side="right", padx=4, pady=18)

        ctk.CTkButton(
            self.ust_bar,
            text="📄 Günlük PDF",
            fg_color="#D97706",
            hover_color="#B45309",
            text_color="white",
            width=110,
            command=lambda: self.pdf_raporu_ac(),
        ).pack(side="right", padx=4, pady=18)

        ctk.CTkButton(
            self.ust_bar,
            text="📊 Excel",
            fg_color="#059669",
            hover_color="#047857",
            text_color="white",
            width=90,
            command=lambda: webbrowser.open(EXCEL_URL),
        ).pack(side="right", padx=4, pady=18)

        # NÖBETÇİ ÖĞRETMEN & CANLI BAĞLANTI ŞERİDİ
        self.nobetci_bari = ctk.CTkFrame(
            self,
            fg_color="#FEF3C7",
            height=34,
            corner_radius=0,
            border_color="#FDE68A",
            border_width=1,
        )
        self.nobetci_bari.pack(fill="x", side="top")

        self.lbl_nobetci_durum = ctk.CTkLabel(
            self.nobetci_bari,
            text="Nöbetçi Öğretmen Kontrol Ediliyor...",
            font=ctk.CTkFont(size=12, weight="bold"),
            text_color="#92400E",
        )
        self.lbl_nobetci_durum.pack(side="left", padx=20, pady=4)

        self.lbl_baglanti_durum = ctk.CTkLabel(
            self.nobetci_bari,
            text="Bağlanıyor...",
            font=ctk.CTkFont(size=11),
            text_color="#475569",
        )
        self.lbl_baglanti_durum.pack(side="right", padx=20, pady=4)

        # ÖĞRENCİ SAAT KISITLAMASI & TÜM OKUL ÖZET ŞERİDİ
        self.ozet_bari = ctk.CTkFrame(
            self,
            fg_color="#F1F5F9",
            height=34,
            corner_radius=0,
            border_color="#E2E8F0",
            border_width=1,
        )
        self.ozet_bari.pack(fill="x", side="top")

        self.lbl_saat_kurali = ctk.CTkLabel(
            self.ozet_bari,
            text="Saat durumu kontrol ediliyor...",
            font=ctk.CTkFont(size=11, weight="bold"),
            text_color="#334155",
            corner_radius=6,
            padx=10,
            pady=3,
        )
        self.lbl_saat_kurali.pack(side="left", padx=16, pady=4)

        self.lbl_genel_ozet = ctk.CTkLabel(
            self.ozet_bari,
            text="Tüm Okul: Yükleniyor...",
            font=ctk.CTkFont(size=11, weight="bold"),
            text_color="#0F172A",
        )
        self.lbl_genel_ozet.pack(side="right", padx=16, pady=4)

        # DİNAMİK UYARI BANTLARI (DUYURU / GÜVENLİK ALARMI / SOS)
        self.duyuru_bari = ctk.CTkFrame(self, fg_color="#DBEAFE", corner_radius=8, border_color="#3B82F6", border_width=1)
        self.lbl_duyuru_metin = ctk.CTkLabel(
            self.duyuru_bari, text="", font=ctk.CTkFont(size=12, weight="bold"), text_color="#1E3A8A"
        )
        self.lbl_duyuru_metin.pack(side="left", padx=14, pady=5)

        self.guvenlik_bari = ctk.CTkFrame(self, fg_color="#FEE2E2", corner_radius=8, border_color="#DC2626", border_width=1)
        self.lbl_guvenlik_metin = ctk.CTkLabel(
            self.guvenlik_bari, text="", font=ctk.CTkFont(size=12, weight="bold"), text_color="#991B1B"
        )
        self.lbl_guvenlik_metin.pack(side="left", padx=14, pady=5)

        self.acil_durum_bari = ctk.CTkFrame(
            self,
            fg_color="#FEE2E2",
            height=45,
            corner_radius=8,
            border_color="#EF4444",
            border_width=1,
        )
        self.lbl_acil_metin = ctk.CTkLabel(
            self.acil_durum_bari,
            text="",
            font=ctk.CTkFont(size=13, weight="bold"),
            text_color="#B91C1C",
        )
        self.lbl_acil_metin.pack(side="left", padx=15, pady=8)

        # Ana Sekmeler
        self.tabview = ctk.CTkTabview(
            self,
            width=1220,
            fg_color="#FFFFFF",
            segmented_button_selected_color="#0F766E",
            segmented_button_selected_hover_color="#115E59",
            segmented_button_unselected_color="#E2E8F0",
        )
        self.tabview.pack(padx=14, pady=6, fill="both", expand=True)

        self.tab_takip = self.tabview.add("📊 Canlı Takip")
        self.tab_ogr_ekle = self.tabview.add("➕ Öğrenci Ekle")
        self.tab_servis_yonet = self.tabview.add("🚌 Servis Yönetimi")
        self.tab_raporlar = self.tabview.add("📑 Raporlar & MEB Puantaj")
        self.tab_ayarlar = self.tabview.add("⚙️ Saat, Duyuru & Nöbetçiler")

        self.kur_takip_ekrani()
        self.kur_ogrenci_ekle_ekrani()
        self.kur_servis_ekle_ekrani()
        self.kur_raporlar_ekrani()
        self.kur_ayarlar_ekrani()

        self._saat_durumunu_guncelle()
        self._oto_timer_id = self.after(6000, self.otomatik_canli_kontrol)

    def _saat_durumunu_guncelle(self):
        if not hasattr(self, "lbl_saat_kurali") or not self.lbl_saat_kurali.winfo_exists():
            return
        metin, bg, fg = ogrenci_saat_durumu_tr(self.saat_ayarlari)
        self.lbl_saat_kurali.configure(text=metin, fg_color=bg, text_color=fg)

    def pdf_raporu_ac(self, tarih=None):
        if not self.token:
            return
        url = f"{WEBHOOK_URL}?islem=pdf_indir&token={self.token}"
        if tarih:
            url += f"&tarih={tarih}"
        webbrowser.open(url)

    def oturum_doldu(self):
        self.ekrani_kilitle(uyari_mesaji="Oturum süresi doldu, lütfen tekrar giriş yapınız.")

    def ekrani_kilitle(self, uyari_mesaji=""):
        if self._oto_timer_id is not None:
            try:
                self.after_cancel(self._oto_timer_id)
            except Exception:
                pass
            self._oto_timer_id = None

        if self.aktif_acil_pencere is not None:
            try:
                if self.aktif_acil_pencere.winfo_exists():
                    self.aktif_acil_pencere.destroy()
            except Exception:
                pass
            self.aktif_acil_pencere = None

        for attr in (
            "ust_bar",
            "nobetci_bari",
            "ozet_bari",
            "duyuru_bari",
            "guvenlik_bari",
            "acil_durum_bari",
            "tabview",
        ):
            widget = getattr(self, attr, None)
            if widget is not None:
                try:
                    if widget.winfo_exists():
                        widget.destroy()
                except Exception:
                    pass

        self.aktif_kullanici = None
        self.token = None
        self.secili_plaka = None
        self.arama_metni = ""
        self.gosterilen_acil_id = -1
        self._son_guvenlik_sayisi = 0
        self._cekiliyor = False
        self._islem_yapiliyor = False
        self._son_render_imzasi = None
        self._saat_formu_dolduruldu = False
        self.kur_giris_ekrani(uyari_mesaji=uyari_mesaji)

    # -----------------------------------------------------------------------
    # SEKME 1: CANLI SERVİS TAKİP
    # -----------------------------------------------------------------------
    def kur_takip_ekrani(self):
        ust_satir = ctk.CTkFrame(self.tab_takip, fg_color="transparent")
        ust_satir.pack(fill="x", padx=10, pady=(4, 2))

        self.ent_arama = ctk.CTkEntry(
            ust_satir,
            width=280,
            height=32,
            fg_color="#F1F5F9",
            text_color="#0F172A",
            placeholder_text_color="#64748B",
            border_color="#CBD5E1",
            placeholder_text="🔍 Tüm okulda öğrenci no veya ad ara...",
        )
        self.ent_arama.pack(side="left", padx=(0, 6))
        self.ent_arama.bind("<KeyRelease>", self._arama_degisti)

        ctk.CTkButton(
            ust_satir,
            text="✕ Temizle",
            width=70,
            height=32,
            fg_color="#E2E8F0",
            hover_color="#CBD5E1",
            text_color="#334155",
            font=ctk.CTkFont(size=11, weight="bold"),
            command=self._aramayi_temizle,
        ).pack(side="left", padx=(0, 10))

        self.lbl_islem_bilgi = ctk.CTkLabel(
            ust_satir,
            text="",
            font=ctk.CTkFont(size=11, weight="bold"),
            text_color="#0F766E",
        )
        self.lbl_islem_bilgi.pack(side="right", padx=6)

        self.plaka_bar = ctk.CTkScrollableFrame(
            self.tab_takip,
            height=40,
            orientation="horizontal",
            fg_color="#F1F5F9",
        )
        self.plaka_bar.pack(fill="x", padx=10, pady=2)

        self.kart_sofor = ctk.CTkFrame(
            self.tab_takip,
            fg_color="#F0F9FF",
            border_color="#BAE6FD",
            border_width=1,
            corner_radius=10,
        )
        self.kart_sofor.pack(fill="x", padx=10, pady=2)

        self.lbl_sofor_bilgi = ctk.CTkLabel(
            self.kart_sofor,
            text="Servis seçiniz...",
            font=ctk.CTkFont(size=12, weight="bold"),
            text_color="#0369A1",
        )
        self.lbl_sofor_bilgi.pack(side="left", padx=14, pady=5)

        def qr_yazdir_ac():
            if not self.secili_plaka:
                return
            norm_p = normalize_plaka(self.secili_plaka)
            srv = next(
                (s for s in self.servisler if normalize_plaka(s.get("plaka", "")) == norm_p),
                {"plaka": self.secili_plaka, "hatAdi": "", "guzergah": "", "soforAdi": ""},
            )
            self.servis_qr_etiket_ac([srv], cift_kopya=True)

        ctk.CTkButton(
            self.kart_sofor,
            text="🖨️ QR Etiket Yazdır",
            fg_color="#0369A1",
            hover_color="#075985",
            text_color="white",
            font=ctk.CTkFont(size=11, weight="bold"),
            width=145,
            height=26,
            command=qr_yazdir_ac,
        ).pack(side="right", padx=10, pady=5)

        # Şoför Gecikme / Arıza Uyarı Satırı (sadece aktifken görünür)
        self.sofor_uyari_kutu = ctk.CTkFrame(
            self.tab_takip, fg_color="#FEF3C7", border_color="#F59E0B", border_width=1, corner_radius=8
        )
        self.lbl_sofor_uyari = ctk.CTkLabel(
            self.sofor_uyari_kutu, text="", font=ctk.CTkFont(size=11, weight="bold"), text_color="#92400E"
        )
        self.lbl_sofor_uyari.pack(side="left", padx=12, pady=4)

        self.asama_kutu = ctk.CTkFrame(
            self.tab_takip,
            fg_color="#F8FAFC",
            border_color="#E2E8F0",
            border_width=1,
            corner_radius=8,
        )
        self.asama_kutu.pack(fill="x", padx=10, pady=2)

        self.lbl_sabah_geldi = ctk.CTkLabel(
            self.asama_kutu,
            text="1. Sabah Okula Geliş: ⏳ Bekleniyor",
            font=ctk.CTkFont(size=11, weight="bold"),
            text_color="#64748B",
        )
        self.lbl_sabah_geldi.pack(side="left", padx=12, pady=5)

        self.lbl_sabah_tamam = ctk.CTkLabel(
            self.asama_kutu,
            text="2. Sabah İndirme: ⏳ Devam Ediyor",
            font=ctk.CTkFont(size=11, weight="bold"),
            text_color="#64748B",
        )
        self.lbl_sabah_tamam.pack(side="left", padx=12, pady=5)

        self.lbl_aksam_hareket = ctk.CTkLabel(
            self.asama_kutu,
            text="3. Akşam Çıkış: ⏳ Bekleniyor",
            font=ctk.CTkFont(size=11, weight="bold"),
            text_color="#64748B",
        )
        self.lbl_aksam_hareket.pack(side="left", padx=12, pady=5)

        self.btn_sabah_tamam_onay = ctk.CTkButton(
            self.asama_kutu,
            text="🏁 Sabah İndirmeyi Bitir",
            fg_color="#0284C7",
            hover_color="#0369A1",
            text_color="white",
            font=ctk.CTkFont(size=11, weight="bold"),
            width=155,
            height=26,
            command=self.yonetici_sabah_tamam_onayla,
        )
        self.btn_sabah_tamam_onay.pack(side="right", padx=10, pady=4)

        # Sayaç Kartları (5 kart: Serviste / Okulda / Eve / İzinli / Beklenen)
        self.sayac_kutu = ctk.CTkFrame(self.tab_takip, fg_color="transparent")
        self.sayac_kutu.pack(fill="x", padx=10, pady=3)

        self.lbl_sayac_binen = self._sayac_kutusu_olustur(self.sayac_kutu, "🟢 Serviste: 0", "#DCFCE7", "#86EFAC", "#166534")
        self.lbl_sayac_inen = self._sayac_kutusu_olustur(self.sayac_kutu, "🔵 Okulda: 0", "#E0F2FE", "#7DD3FC", "#075985")
        self.lbl_sayac_eve = self._sayac_kutusu_olustur(self.sayac_kutu, "✅ Eve Ulaştı: 0", "#CCFBF1", "#5EEAD4", "#0F766E")
        self.lbl_sayac_izinli = self._sayac_kutusu_olustur(self.sayac_kutu, "📋 İzinli: 0", "#EDE9FE", "#C4B5FD", "#5B21B6")
        self.lbl_sayac_bekleyen = self._sayac_kutusu_olustur(self.sayac_kutu, "🟠 Beklenen: 0", "#FEF3C7", "#FDE68A", "#9A3412")

        self.liste_cerceve = ctk.CTkScrollableFrame(self.tab_takip, height=330, fg_color="#F8FAFC")
        self.liste_cerceve.pack(fill="both", expand=True, padx=10, pady=4)

    def _sayac_kutusu_olustur(self, parent, metin, bg, border, fg):
        box = ctk.CTkFrame(parent, fg_color=bg, border_color=border, border_width=1, corner_radius=8)
        box.pack(side="left", padx=3, fill="x", expand=True)
        lbl = ctk.CTkLabel(box, text=metin, font=ctk.CTkFont(size=12, weight="bold"), text_color=fg)
        lbl.pack(pady=4)
        return lbl

    def _arama_degisti(self, _event=None):
        yeni = self.ent_arama.get().strip()
        if yeni != self.arama_metni:
            self.arama_metni = yeni
            self._son_render_imzasi = None
            self.listeyi_doldur(zorla=True)

    def _aramayi_temizle(self):
        self.ent_arama.delete(0, "end")
        if self.arama_metni:
            self.arama_metni = ""
            self._son_render_imzasi = None
            self.listeyi_doldur(zorla=True)

    # -----------------------------------------------------------------------
    # SEKME 2: ÖĞRENCİ EKLE
    # -----------------------------------------------------------------------
    def kur_ogrenci_ekle_ekrani(self):
        f = ctk.CTkFrame(
            self.tab_ogr_ekle,
            fg_color="#FFFFFF",
            border_color="#CBD5E1",
            border_width=1,
            corner_radius=12,
        )
        f.pack(padx=40, pady=14, fill="both", expand=True)

        ctk.CTkLabel(
            f, text="Yeni Öğrenci Tanımlama", font=ctk.CTkFont(size=16, weight="bold"), text_color="#0F766E"
        ).grid(row=0, column=0, columnspan=2, pady=10)

        ctk.CTkLabel(
            f,
            text="(Mevcut bir öğrenciyi düzenlemek veya silmek için 'Canlı Takip' sekmesindeki ✏️ / 🗑️ butonlarını kullanabilirsiniz.)",
            font=ctk.CTkFont(size=11),
            text_color="#64748B",
        ).grid(row=1, column=0, columnspan=2, pady=(0, 8))

        alanlar = [
            ("Okul No:", "ent_no", "Örn: 105"),
            ("Ad Soyad:", "ent_ad", "Örn: Ali Yılmaz"),
            ("Sınıf:", "ent_sinif", "Örn: 11/A"),
            ("Köy / Durak:", "ent_durak", "Örn: Kırmakaya Meydan"),
            ("Servis Plakası:", "ent_plaka", "Örn: 46 KY 101"),
            ("Veli Telefonu:", "ent_veli_tel", "Örn: 05551112233"),
            ("Öğrenci Telefonu (Lise):", "ent_ogr_tel", "Örn: 05441112233"),
            ("Giriş Şifresi (TC Son 4):", "ent_sifre", "Örn: 1453"),
        ]
        for idx, (etiket, attr, placeholder) in enumerate(alanlar, start=2):
            ctk.CTkLabel(f, text=etiket, font=ctk.CTkFont(weight="bold"), text_color="#0F172A").grid(
                row=idx, column=0, padx=20, pady=5, sticky="e"
            )
            ent = ctk.CTkEntry(
                f,
                width=300,
                fg_color="#F1F5F9",
                text_color="#0F172A",
                placeholder_text_color="#64748B",
                border_color="#94A3B8",
                placeholder_text=placeholder,
            )
            ent.grid(row=idx, column=1, padx=20, pady=5, sticky="w")
            setattr(self, attr, ent)

        self.btn_kaydet_ogr = ctk.CTkButton(
            f,
            text="💾 Öğrenciyi Buluta Kaydet (Telefonlara Gönder)",
            fg_color="#0F766E",
            hover_color="#115E59",
            text_color="white",
            font=ctk.CTkFont(size=13, weight="bold"),
            height=38,
            command=self.ogrenci_kaydet_bulut,
        )
        self.btn_kaydet_ogr.grid(row=10, column=0, columnspan=2, pady=(14, 6))

        self.lbl_ogr_durum = ctk.CTkLabel(f, text="", font=ctk.CTkFont(size=12, weight="bold"))
        self.lbl_ogr_durum.grid(row=11, column=0, columnspan=2, pady=(0, 8))

    # -----------------------------------------------------------------------
    # SEKME 3: SERVİS YÖNETİMİ (EKLE + DÜZENLE / SİL LİSTESİ)
    # -----------------------------------------------------------------------
    def kur_servis_ekle_ekrani(self):
        dis = ctk.CTkFrame(self.tab_servis_yonet, fg_color="transparent")
        dis.pack(fill="both", expand=True, padx=10, pady=8)

        sol = ctk.CTkFrame(dis, fg_color="#FFFFFF", border_color="#CBD5E1", border_width=1, corner_radius=12, width=440)
        sol.pack(side="left", fill="y", padx=(0, 10))
        sol.pack_propagate(False)

        ctk.CTkLabel(
            sol,
            text="Yeni Köy Servisi Ekle",
            font=ctk.CTkFont(size=15, weight="bold"),
            text_color="#0284C7",
        ).pack(pady=(14, 10))

        for etiket, attr, ph in [
            ("Plaka:", "ent_s_plaka", "Örn: 46 KY 105"),
            ("Hat Adı:", "ent_s_hat", "Örn: 5. Hat"),
            ("Güzergah Durakları:", "ent_s_guzergah", "Örn: Köy ➔ Okul"),
            ("Şoför Adı:", "ent_s_sofor", "Örn: Hasan Yılmaz"),
            ("Şoför Telefonu:", "ent_s_tel", "Örn: 05321112233"),
        ]:
            ctk.CTkLabel(sol, text=etiket, font=ctk.CTkFont(size=12, weight="bold"), text_color="#0F172A").pack(
                anchor="w", padx=24, pady=(6, 2)
            )
            ent = ctk.CTkEntry(
                sol,
                width=380,
                fg_color="#F1F5F9",
                text_color="#0F172A",
                placeholder_text_color="#64748B",
                border_color="#94A3B8",
                placeholder_text=ph,
            )
            ent.pack(padx=24)
            setattr(self, attr, ent)

        self.btn_kaydet_servis = ctk.CTkButton(
            sol,
            text="🚌 Servisi Kaydet",
            fg_color="#0284C7",
            hover_color="#0369A1",
            text_color="white",
            font=ctk.CTkFont(size=13, weight="bold"),
            height=38,
            width=380,
            command=self.servis_kaydet_bulut,
        )
        self.btn_kaydet_servis.pack(pady=(18, 6))

        self.lbl_servis_durum = ctk.CTkLabel(sol, text="", font=ctk.CTkFont(size=11, weight="bold"), wraplength=380)
        self.lbl_servis_durum.pack(pady=(0, 8))

        sag = ctk.CTkFrame(dis, fg_color="#FFFFFF", border_color="#CBD5E1", border_width=1, corner_radius=12)
        sag.pack(side="right", fill="both", expand=True)

        sag_ust = ctk.CTkFrame(sag, fg_color="transparent")
        sag_ust.pack(fill="x", padx=12, pady=(10, 6))
        ctk.CTkLabel(
            sag_ust,
            text="Kayıtlı Servisler (QR Etiket / Düzenle / Sil)",
            font=ctk.CTkFont(size=15, weight="bold"),
            text_color="#0F766E",
        ).pack(side="left")
        ctk.CTkButton(
            sag_ust,
            text="🖨️ Tüm Servis QR Etiketleri",
            fg_color="#0F766E",
            hover_color="#115E59",
            text_color="white",
            font=ctk.CTkFont(size=11, weight="bold"),
            width=180,
            height=28,
            command=lambda: self.servis_qr_etiket_ac(self.servisler, cift_kopya=False),
        ).pack(side="right")

        self.servis_yonetim_liste = ctk.CTkScrollableFrame(sag, fg_color="#F8FAFC")
        self.servis_yonetim_liste.pack(fill="both", expand=True, padx=10, pady=(0, 10))

    # -----------------------------------------------------------------------
    # SEKME 4: GEÇMİŞ TARİH & MEB AYLIK SERVİS PUANTAJ
    # -----------------------------------------------------------------------
    def kur_raporlar_ekrani(self):
        ust = ctk.CTkFrame(self.tab_raporlar, fg_color="transparent")
        ust.pack(fill="x", padx=12, pady=8)

        # Sol Kart: Geçmiş Gün Sorgulama
        sol = ctk.CTkFrame(ust, fg_color="#F8FAFC", border_color="#CBD5E1", border_width=1, corner_radius=10)
        sol.pack(side="left", fill="both", expand=True, padx=(0, 8))

        ctk.CTkLabel(
            sol, text="📅 Geçmiş Gün Yoklama & Resmi PDF", font=ctk.CTkFont(size=13, weight="bold"), text_color="#0F766E"
        ).pack(anchor="w", padx=14, pady=(10, 6))

        satir1 = ctk.CTkFrame(sol, fg_color="transparent")
        satir1.pack(fill="x", padx=14, pady=(0, 10))

        self.ent_gecmis_tarih = ctk.CTkEntry(
            satir1,
            width=140,
            fg_color="#FFFFFF",
            text_color="#0F172A",
            border_color="#94A3B8",
            placeholder_text="GG.AA.YYYY",
        )
        self.ent_gecmis_tarih.insert(0, datetime.now(TR_TZ).strftime("%d.%m.%Y"))
        self.ent_gecmis_tarih.pack(side="left", padx=(0, 8))

        ctk.CTkButton(
            satir1,
            text="🔍 Günü Sorgula",
            fg_color="#0F766E",
            hover_color="#115E59",
            text_color="white",
            width=120,
            command=self.gecmis_gun_sorgula,
        ).pack(side="left", padx=4)

        ctk.CTkButton(
            satir1,
            text="📄 Seçili Günün Resmi PDF'i",
            fg_color="#D97706",
            hover_color="#B45309",
            text_color="white",
            width=180,
            command=lambda: self.pdf_raporu_ac(tarih=self.ent_gecmis_tarih.get().strip()),
        ).pack(side="left", padx=4)

        # Sağ Kart: MEB Aylık Puantaj
        sag = ctk.CTkFrame(ust, fg_color="#F0F9FF", border_color="#BAE6FD", border_width=1, corner_radius=10)
        sag.pack(side="right", fill="both", expand=True, padx=(8, 0))

        ctk.CTkLabel(
            sag,
            text="🏛️ MEB Aylık Servis Puantaj & Hakediş Çizelgesi",
            font=ctk.CTkFont(size=13, weight="bold"),
            text_color="#0369A1",
        ).pack(anchor="w", padx=14, pady=(10, 6))

        satir2 = ctk.CTkFrame(sag, fg_color="transparent")
        satir2.pack(fill="x", padx=14, pady=(0, 10))

        simdi = datetime.now(TR_TZ)
        self.combo_puantaj_ay = ctk.CTkComboBox(
            satir2, values=AY_ADLARI, width=135, fg_color="#FFFFFF", border_color="#94A3B8"
        )
        self.combo_puantaj_ay.set(AY_ADLARI[simdi.month - 1])
        self.combo_puantaj_ay.pack(side="left", padx=(0, 6))

        yillar = [str(simdi.year - 1), str(simdi.year), str(simdi.year + 1)]
        self.combo_puantaj_yil = ctk.CTkComboBox(
            satir2, values=yillar, width=85, fg_color="#FFFFFF", border_color="#94A3B8"
        )
        self.combo_puantaj_yil.set(str(simdi.year))
        self.combo_puantaj_yil.pack(side="left", padx=(0, 8))

        ctk.CTkButton(
            satir2,
            text="📊 Puantaj Önizle",
            fg_color="#0284C7",
            hover_color="#0369A1",
            text_color="white",
            width=130,
            command=self.aylik_puantaj_onizle,
        ).pack(side="left", padx=4)

        ctk.CTkButton(
            satir2,
            text="🖨️ Resmi MEB PDF İndir",
            fg_color="#166534",
            hover_color="#14532D",
            text_color="white",
            width=165,
            command=self.aylik_puantaj_pdf_ac,
        ).pack(side="left", padx=4)

        self.lbl_rapor_baslik = ctk.CTkLabel(
            self.tab_raporlar,
            text="Sorgulama yapmak için yukarıdan tarih veya ay seçiniz.",
            font=ctk.CTkFont(size=12, weight="bold"),
            text_color="#334155",
        )
        self.lbl_rapor_baslik.pack(anchor="w", padx=16, pady=(4, 4))

        self.rapor_sonuc_cerceve = ctk.CTkScrollableFrame(self.tab_raporlar, fg_color="#F8FAFC")
        self.rapor_sonuc_cerceve.pack(fill="both", expand=True, padx=12, pady=(0, 10))

    def _secili_puantaj_ay_yil(self):
        ay_str = self.combo_puantaj_ay.get().split("-")[0].strip()
        yil_str = self.combo_puantaj_yil.get().strip()
        return int(yil_str), int(ay_str)

    def aylik_puantaj_pdf_ac(self):
        if not self.token:
            return
        yil, ay = self._secili_puantaj_ay_yil()
        url = f"{WEBHOOK_URL}?islem=aylik_puantaj_pdf&yil={yil}&ay={ay}&token={self.token}"
        webbrowser.open(url)

    def aylik_puantaj_onizle(self):
        if not self.token:
            return
        yil, ay = self._secili_puantaj_ay_yil()
        self.lbl_rapor_baslik.configure(text=f"⏳ {yil}/{ay:02d} MEB Aylık Servis Puantajı hesaplanıyor...")

        def _cek():
            res = api_get({"islem": "aylik_puantaj_veri", "yil": str(yil), "ay": str(ay), "token": self.token})
            self.after(0, lambda: self._puantaj_goster(res))

        threading.Thread(target=_cek, daemon=True).start()

    def _puantaj_goster(self, res):
        for w in self.rapor_sonuc_cerceve.winfo_children():
            w.destroy()
        if res.get("yetkisiz"):
            self.oturum_doldu()
            return
        if not res.get("basarili"):
            self.lbl_rapor_baslik.configure(text=f"❌ Hata: {res.get('hata', 'Alınamadı')}")
            return

        servisler = res.get("servisler", [])
        self.lbl_rapor_baslik.configure(
            text=f"🏛️ MEB Aylık Servis Puantaj Özeti — {res.get('ayAdi', '')} ({len(servisler)} Servis)"
        )
        for s in servisler:
            kart = ctk.CTkFrame(
                self.rapor_sonuc_cerceve, fg_color="#FFFFFF", border_color="#CBD5E1", border_width=1, corner_radius=8
            )
            kart.pack(fill="x", pady=4, padx=6)
            ctk.CTkLabel(
                kart,
                text=f"🚌 {s.get('plaka')}  ({s.get('hatAdi', '')} — {s.get('guzergah', '')})",
                font=ctk.CTkFont(size=13, weight="bold"),
                text_color="#0F172A",
            ).pack(side="left", padx=12, pady=8)
            ctk.CTkLabel(
                kart,
                text=f"Şoför: {s.get('soforAdi', '-')} | Öğr: {s.get('ogrenciSayisi', 0)}",
                font=ctk.CTkFont(size=11),
                text_color="#475569",
            ).pack(side="left", padx=10)
            hak = str(s.get("hakedisGun", 0)).replace(".", ",")
            ctk.CTkLabel(
                kart,
                text=f"Tam: {s.get('tamGun', 0)}  |  Yarım: {s.get('yarimGun', 0)}  |  Hakediş: {hak} Gün",
                font=ctk.CTkFont(size=12, weight="bold"),
                text_color="#166534",
            ).pack(side="right", padx=14)

    def gecmis_gun_sorgula(self):
        if not self.token:
            return
        tarih = self.ent_gecmis_tarih.get().strip()
        if not tarih:
            return
        self.lbl_rapor_baslik.configure(text=f"⏳ {tarih} kayıtları getiriliyor...")

        def _cek():
            res = api_get({"islem": "gecmis_gun_getir", "tarih": tarih, "token": self.token})
            self.after(0, lambda: self._gecmis_gun_goster(res))

        threading.Thread(target=_cek, daemon=True).start()

    def _gecmis_gun_goster(self, res):
        for w in self.rapor_sonuc_cerceve.winfo_children():
            w.destroy()
        if res.get("yetkisiz"):
            self.oturum_doldu()
            return
        if not res.get("basarili"):
            self.lbl_rapor_baslik.configure(text=f"❌ Hata: {res.get('hata', 'Alınamadı')}")
            return

        hareketler = res.get("hareketler", [])
        self.lbl_rapor_baslik.configure(
            text=f"📅 {res.get('tarih', '')} ({res.get('gun', '')}) — Toplam {len(hareketler)} Hareket Kaydı"
        )
        if not hareketler:
            ctk.CTkLabel(
                self.rapor_sonuc_cerceve,
                text="Bu tarihte herhangi bir servis/öğrenci hareketi bulunmamaktadır.",
                text_color="#64748B",
            ).pack(pady=24)
            return

        for h in hareketler:
            kart = ctk.CTkFrame(
                self.rapor_sonuc_cerceve, fg_color="#FFFFFF", border_color="#E2E8F0", border_width=1, corner_radius=6
            )
            kart.pack(fill="x", pady=2, padx=6)
            ctk.CTkLabel(
                kart,
                text=f"{h.get('saat', '-')}  |  {h.get('plaka', '-')}",
                font=ctk.CTkFont(size=11, weight="bold"),
                text_color="#0F766E",
                width=140,
                anchor="w",
            ).pack(side="left", padx=10, pady=5)
            ctk.CTkLabel(
                kart,
                text=f"{h.get('adSoyad', '-')} ({h.get('sinif', '-')})",
                font=ctk.CTkFont(size=12, weight="bold"),
                text_color="#1E293B",
            ).pack(side="left", padx=8)
            ctk.CTkLabel(
                kart,
                text=f"{h.get('islem', '-')}",
                font=ctk.CTkFont(size=11, weight="bold"),
                text_color="#0369A1",
            ).pack(side="left", padx=10)
            ctk.CTkLabel(
                kart,
                text=f"{h.get('yontem', '-')} • {h.get('ogretmen', '-')}",
                font=ctk.CTkFont(size=10),
                text_color="#64748B",
            ).pack(side="right", padx=10)

    # -----------------------------------------------------------------------
    # SEKME 5: DİNAMİK SAAT AYARLARI, OKUL DUYURUSU & NÖBETÇİ YÖNETİMİ
    # -----------------------------------------------------------------------
    def kur_ayarlar_ekrani(self):
        dis = ctk.CTkFrame(self.tab_ayarlar, fg_color="transparent")
        dis.pack(fill="both", expand=True, padx=10, pady=8)

        # SOL SÜTUN: SAAT & BİLDİRİM AYARLARI + DUYURU
        sol = ctk.CTkScrollableFrame(dis, fg_color="transparent", width=500)
        sol.pack(side="left", fill="y", padx=(0, 10))

        # 1. Saat & Bildirim Ayarları Kartı
        saat_kart = ctk.CTkFrame(sol, fg_color="#FFFFFF", border_color="#CBD5E1", border_width=1, corner_radius=12)
        saat_kart.pack(fill="x", pady=(0, 10))

        ctk.CTkLabel(
            saat_kart,
            text="⏰ Kilit Saatleri ve Android Bildirim Saatleri (GMT+3)",
            font=ctk.CTkFont(size=13, weight="bold"),
            text_color="#0F766E",
        ).pack(pady=(10, 4))

        grid_f = ctk.CTkFrame(saat_kart, fg_color="transparent")
        grid_f.pack(padx=12, pady=4, fill="x")

        saat_alanlari = [
            ("Sabah Bindim Açılış:", "ent_sb_bas", "sabahBinisBas"),
            ("Sabah Bindim Kapanış:", "ent_sb_bit", "sabahBinisBit"),
            ("Sabah İndim Açılış:", "ent_si_bas", "sabahInisBas"),
            ("Sabah İndim Kapanış:", "ent_si_bit", "sabahInisBit"),
            ("Pazartesi Akşam Açılış:", "ent_pzt_ak", "pztAksamBas"),
            ("Diğer Günler Akşam Açılış:", "ent_dig_ak", "digerAksamBas"),
            ("Akşam Tam Kapanış:", "ent_ak_bit", "aksamBit"),
            ("🔔 Öğr. Sabah Bildirim:", "ent_b_sabah", "bildirimSabah"),
            ("🔔 Nöbetçi Sabah Bildirim:", "ent_b_nobet", "bildirimNobetci"),
            ("🔔 Pzt Akşam Bildirim:", "ent_b_pzt", "bildirimPztAksam"),
            ("🔔 Salı Akşam Bildirim:", "ent_b_sali", "bildirimSaliAksam"),
            ("🔔 Çar-Per-Cum Akşam Bildirim:", "ent_b_diger", "bildirimDigerAksam"),
            ("🔔 Akşam 'İndiniz mi?' Bildirim:", "ent_b_inis", "bildirimAksamInis"),
        ]
        for idx, (etiket, attr, key) in enumerate(saat_alanlari):
            ctk.CTkLabel(grid_f, text=etiket, font=ctk.CTkFont(size=11, weight="bold"), text_color="#1E293B").grid(
                row=idx, column=0, sticky="e", padx=(4, 10), pady=2
            )
            ent = ctk.CTkEntry(grid_f, width=105, height=26, fg_color="#F1F5F9", border_color="#94A3B8")
            ent.insert(0, str(self.saat_ayarlari.get(key, "")))
            ent.grid(row=idx, column=1, sticky="w", pady=2)
            setattr(self, attr, ent)

        self.var_hafta_sonu = ctk.BooleanVar(value=True)
        self.chk_hafta_sonu = ctk.CTkCheckBox(
            saat_kart,
            text="Cumartesi ve Pazar öğrenci sistemi tamamen kapalı olsun",
            variable=self.var_hafta_sonu,
            font=ctk.CTkFont(size=11, weight="bold"),
            text_color="#334155",
        )
        self.chk_hafta_sonu.pack(pady=(6, 6))

        self.btn_saat_kaydet = ctk.CTkButton(
            saat_kart,
            text="💾 Saat & Bildirim Kurallarını Tüm Telefonlara Uygula",
            fg_color="#0F766E",
            hover_color="#115E59",
            text_color="white",
            font=ctk.CTkFont(size=12, weight="bold"),
            height=34,
            command=self.saat_ayarlarini_kaydet,
        )
        self.btn_saat_kaydet.pack(pady=(4, 4), padx=16, fill="x")

        self.lbl_saat_kayit_durum = ctk.CTkLabel(saat_kart, text="", font=ctk.CTkFont(size=11, weight="bold"))
        self.lbl_saat_kayit_durum.pack(pady=(0, 8))

        # 2. Okul & Plaka Bazlı Canlı Duyuru Kartı
        duyuru_kart = ctk.CTkFrame(sol, fg_color="#FFFFFF", border_color="#CBD5E1", border_width=1, corner_radius=12)
        duyuru_kart.pack(fill="both", expand=True)

        ctk.CTkLabel(
            duyuru_kart,
            text="📢 Canlı Duyuru & Plaka Bazlı Bildirim Yönetimi",
            font=ctk.CTkFont(size=13, weight="bold"),
            text_color="#0369A1",
        ).pack(pady=(8, 3))

        hedef_satir = ctk.CTkFrame(duyuru_kart, fg_color="transparent")
        hedef_satir.pack(fill="x", padx=14, pady=(2, 3))

        ctk.CTkLabel(
            hedef_satir,
            text="Hedef:",
            font=ctk.CTkFont(size=11, weight="bold"),
            text_color="#334155",
        ).pack(side="left", padx=(0, 6))

        self.combo_duyuru_hedef = ctk.CTkComboBox(
            hedef_satir,
            values=["🌐 Tüm Okul (Herkes)"],
            width=260,
            fg_color="#F8FAFC",
            state="readonly",
        )
        self.combo_duyuru_hedef.set("🌐 Tüm Okul (Herkes)")
        self.combo_duyuru_hedef.pack(side="left", fill="x", expand=True)

        self.combo_duyuru_onem = ctk.CTkComboBox(
            hedef_satir,
            values=["Normal Duyuru", "Acil Uyarı"],
            width=125,
            fg_color="#F8FAFC",
            state="readonly",
        )
        self.combo_duyuru_onem.set("Normal Duyuru")
        self.combo_duyuru_onem.pack(side="right", padx=(8, 0))

        self.txt_duyuru = ctk.CTkTextbox(
            duyuru_kart, height=56, fg_color="#F1F5F9", border_color="#94A3B8", border_width=1
        )
        self.txt_duyuru.pack(fill="x", padx=14, pady=(2, 4))

        alt_duyuru = ctk.CTkFrame(duyuru_kart, fg_color="transparent")
        alt_duyuru.pack(fill="x", padx=14, pady=(2, 4))

        ctk.CTkButton(
            alt_duyuru,
            text="📢 Duyuru Yayınla",
            fg_color="#0284C7",
            hover_color="#0369A1",
            text_color="white",
            width=140,
            height=30,
            command=self.duyuru_yayinla,
        ).pack(side="left")

        ctk.CTkButton(
            alt_duyuru,
            text="🗑️ Tümünü Kaldır",
            fg_color="#DC2626",
            hover_color="#B91C1C",
            text_color="white",
            width=125,
            height=30,
            command=lambda: self.duyuru_kaldir(hepsi=True),
        ).pack(side="right")

        self.lbl_duyuru_durum = ctk.CTkLabel(duyuru_kart, text="", font=ctk.CTkFont(size=10, weight="bold"))
        self.lbl_duyuru_durum.pack(pady=(0, 2))

        ctk.CTkLabel(
            duyuru_kart,
            text="Aktif Duyurular (İstediğinizi tek tek kaldırabilirsiniz):",
            font=ctk.CTkFont(size=11, weight="bold"),
            text_color="#475569",
            anchor="w",
        ).pack(fill="x", padx=14, pady=(2, 2))

        self.duyuru_liste_frame = ctk.CTkScrollableFrame(duyuru_kart, fg_color="#F8FAFC", height=115)
        self.duyuru_liste_frame.pack(fill="both", expand=True, padx=14, pady=(0, 8))

        # SAĞ SÜTUN: NÖBETÇİ ÇİZELGESİ YÖNETİMİ
        sag = ctk.CTkFrame(dis, fg_color="#FFFFFF", border_color="#CBD5E1", border_width=1, corner_radius=12)
        sag.pack(side="right", fill="both", expand=True)

        baslik_satir = ctk.CTkFrame(sag, fg_color="transparent")
        baslik_satir.pack(fill="x", padx=14, pady=(10, 4))

        ctk.CTkLabel(
            baslik_satir,
            text="🛡️ Nöbetçi Öğretmen & İdareci Çizelgesi",
            font=ctk.CTkFont(size=14, weight="bold"),
            text_color="#0F766E",
        ).pack(side="left")

        ctk.CTkButton(
            baslik_satir,
            text="➕ Yeni Nöbetçi Ekle",
            fg_color="#0F766E",
            hover_color="#115E59",
            text_color="white",
            width=145,
            height=28,
            command=lambda: self.nobetci_modal_ac(None),
        ).pack(side="right")

        self.nobetci_yonetim_liste = ctk.CTkScrollableFrame(sag, fg_color="#F8FAFC")
        self.nobetci_yonetim_liste.pack(fill="both", expand=True, padx=10, pady=(4, 10))

    def _saat_formunu_doldur(self):
        esleme = [
            ("ent_sb_bas", "sabahBinisBas"),
            ("ent_sb_bit", "sabahBinisBit"),
            ("ent_si_bas", "sabahInisBas"),
            ("ent_si_bit", "sabahInisBit"),
            ("ent_pzt_ak", "pztAksamBas"),
            ("ent_dig_ak", "digerAksamBas"),
            ("ent_ak_bit", "aksamBit"),
            ("ent_b_sabah", "bildirimSabah"),
            ("ent_b_nobet", "bildirimNobetci"),
            ("ent_b_pzt", "bildirimPztAksam"),
            ("ent_b_sali", "bildirimSaliAksam"),
            ("ent_b_diger", "bildirimDigerAksam"),
            ("ent_b_inis", "bildirimAksamInis"),
        ]
        for attr, key in esleme:
            ent = getattr(self, attr, None)
            if ent is not None and ent.winfo_exists():
                ent.delete(0, "end")
                ent.insert(0, str(self.saat_ayarlari.get(key, VARSAYILAN_SAAT_AYARLARI[key])))
        if hasattr(self, "var_hafta_sonu"):
            self.var_hafta_sonu.set(bool(self.saat_ayarlari.get("haftaSonuKapali", True)))

    def saat_ayarlarini_kaydet(self):
        if not self.token:
            return
        paket = {
            "token": self.token,
            "islem": "SAAT_AYARLARI_GUNCELLE",
            "sabahBinisBas": self.ent_sb_bas.get().strip(),
            "sabahBinisBit": self.ent_sb_bit.get().strip(),
            "sabahInisBas": self.ent_si_bas.get().strip(),
            "sabahInisBit": self.ent_si_bit.get().strip(),
            "pztAksamBas": self.ent_pzt_ak.get().strip(),
            "digerAksamBas": self.ent_dig_ak.get().strip(),
            "aksamBit": self.ent_ak_bit.get().strip(),
            "bildirimSabah": self.ent_b_sabah.get().strip(),
            "bildirimNobetci": self.ent_b_nobet.get().strip(),
            "bildirimPztAksam": self.ent_b_pzt.get().strip(),
            "bildirimSaliAksam": self.ent_b_sali.get().strip(),
            "bildirimDigerAksam": self.ent_b_diger.get().strip(),
            "bildirimAksamInis": self.ent_b_inis.get().strip(),
            "haftaSonuKapali": bool(self.var_hafta_sonu.get()),
        }
        self.lbl_saat_kayit_durum.configure(text="⏳ Kaydediliyor...", text_color="#0369A1")

        def _gonder():
            res = api_post(paket)
            self.after(0, lambda: self._saat_kayit_sonucu(res))

        threading.Thread(target=_gonder, daemon=True).start()

    def _saat_kayit_sonucu(self, res):
        if res.get("yetkisiz"):
            self.oturum_doldu()
            return
        if res.get("basarili"):
            self.bell()
            if isinstance(res.get("saatAyarlari"), dict):
                self.saat_ayarlari = res["saatAyarlari"]
            self._saat_durumunu_guncelle()
            self.lbl_saat_kayit_durum.configure(
                text="✅ Saat kuralları kaydedildi! Tüm telefonlar 6 sn içinde güncellenir.", text_color="#166534"
            )
        else:
            self.lbl_saat_kayit_durum.configure(
                text=f"❌ {res.get('hata', 'Kaydedilemedi')}", text_color="#DC2626"
            )

    def _duyuru_hedef_seceneklerini_guncelle(self):
        if not hasattr(self, "combo_duyuru_hedef") or not self.combo_duyuru_hedef.winfo_exists():
            return
        secenekler = ["🌐 Tüm Okul (Herkes)"]
        for s in self.servisler:
            plk = str(s.get("plaka", "")).strip()
            hat = str(s.get("hatAdi", "")).strip()
            if plk:
                etiket = f"🚌 {plk} — {hat}" if hat else f"🚌 {plk}"
                secenekler.append(etiket)
        if secenekler != self._son_duyuru_hedef_secenekleri:
            mevcut = self.combo_duyuru_hedef.get()
            self._son_duyuru_hedef_secenekleri = secenekler
            self.combo_duyuru_hedef.configure(values=secenekler)
            if mevcut in secenekler:
                self.combo_duyuru_hedef.set(mevcut)
            else:
                self.combo_duyuru_hedef.set(secenekler[0])

    def _duyuru_listesini_doldur(self):
        if not hasattr(self, "duyuru_liste_frame") or not self.duyuru_liste_frame.winfo_exists():
            return
        imza = json.dumps(self.aktif_duyurular, sort_keys=True, ensure_ascii=False)
        if imza == self._son_duyuru_liste_imzasi:
            return
        self._son_duyuru_liste_imzasi = imza

        for w in self.duyuru_liste_frame.winfo_children():
            w.destroy()

        if not self.aktif_duyurular:
            ctk.CTkLabel(
                self.duyuru_liste_frame,
                text="Şu an yayında aktif duyuru yok.",
                font=ctk.CTkFont(size=11),
                text_color="#64748B",
            ).pack(pady=14)
            return

        for d in self.aktif_duyurular:
            acil_mi = d.get("onem") == "acil"
            hedef = str(d.get("hedef", "TUM") or "TUM").strip()
            tum_mu = hedef.upper() == "TUM"
            saat = str(d.get("saat", "") or "")
            metin = str(d.get("metin", "") or "")
            d_id = str(d.get("id", "") or "")

            kart = ctk.CTkFrame(
                self.duyuru_liste_frame,
                fg_color="#FEF2F2" if acil_mi else "#EFF6FF",
                border_color="#FCA5A5" if acil_mi else "#93C5FD",
                border_width=1,
                corner_radius=8,
            )
            kart.pack(fill="x", pady=3, padx=2)

            ust = ctk.CTkFrame(kart, fg_color="transparent")
            ust.pack(fill="x", padx=8, pady=(5, 2))

            hedef_etiket = "🌐 TÜM OKUL" if tum_mu else f"🚌 {hedef}"
            ctk.CTkLabel(
                ust,
                text=hedef_etiket,
                fg_color="#0284C7" if tum_mu else "#0F766E",
                text_color="white",
                corner_radius=5,
                padx=6,
                pady=1,
                font=ctk.CTkFont(size=10, weight="bold"),
            ).pack(side="left")

            ctk.CTkLabel(
                ust,
                text=f"  {'🚨 ACİL' if acil_mi else '📢 Normal'}  •  {saat}",
                font=ctk.CTkFont(size=10, weight="bold"),
                text_color="#991B1B" if acil_mi else "#1E3A8A",
            ).pack(side="left")

            ctk.CTkButton(
                ust,
                text="🗑️ Kaldır",
                width=68,
                height=22,
                fg_color="#DC2626",
                hover_color="#B91C1C",
                text_color="white",
                font=ctk.CTkFont(size=10, weight="bold"),
                command=lambda did=d_id: self.duyuru_kaldir(duyuru_id=did),
            ).pack(side="right")

            ctk.CTkLabel(
                kart,
                text=metin,
                font=ctk.CTkFont(size=11),
                text_color="#0F172A",
                anchor="w",
                justify="left",
                wraplength=430,
            ).pack(fill="x", padx=8, pady=(0, 6))

    def duyuru_yayinla(self):
        if not self.token:
            return
        metin = self.txt_duyuru.get("1.0", "end").strip()
        if not metin:
            self.lbl_duyuru_durum.configure(text="⚠️ Duyuru metni yazınız.", text_color="#DC2626")
            return
        onem = "acil" if "Acil" in self.combo_duyuru_onem.get() else "normal"
        secilen_hedef = self.combo_duyuru_hedef.get() if hasattr(self, "combo_duyuru_hedef") else "🌐 Tüm Okul (Herkes)"
        if "Tüm Okul" in secilen_hedef:
            hedef = "TUM"
            hedef_bilgi = "tüm okula"
        else:
            hedef = secilen_hedef.replace("🚌", "").split("—")[0].strip()
            hedef_bilgi = f"{hedef} servisine"

        self.lbl_duyuru_durum.configure(text=f"⏳ {hedef_bilgi} yayınlanıyor...", text_color="#0369A1")

        def _gonder():
            res = api_post(
                {
                    "token": self.token,
                    "islem": "DUYURU_YAYINLA",
                    "metin": metin,
                    "onem": onem,
                    "hedef": hedef,
                }
            )
            self.after(0, lambda: self._duyuru_sonucu(res, f"✅ Duyuru {hedef_bilgi} anında yayınlandı!", temizle_metin=True))

        threading.Thread(target=_gonder, daemon=True).start()

    def duyuru_kaldir(self, duyuru_id="", hepsi=False):
        if not self.token:
            return
        if hepsi and len(self.aktif_duyurular) > 1:
            if not messagebox.askyesno(
                "Tüm Duyuruları Kaldır",
                f"Yayındaki {len(self.aktif_duyurular)} duyurunun TAMAMINI kaldırmak istiyor musunuz?",
            ):
                return
        self.lbl_duyuru_durum.configure(text="⏳ Kaldırılıyor...", text_color="#0369A1")
        paket = {"token": self.token, "islem": "DUYURU_KALDIR"}
        if hepsi or not duyuru_id:
            paket["hepsi"] = True
            ok_msg = "✅ Tüm aktif duyurular kaldırıldı."
        else:
            paket["duyuruId"] = duyuru_id
            ok_msg = "✅ Seçilen duyuru kaldırıldı."

        def _gonder():
            res = api_post(paket)
            self.after(0, lambda: self._duyuru_sonucu(res, ok_msg))

        threading.Thread(target=_gonder, daemon=True).start()

    def _duyuru_sonucu(self, res, ok_mesaj, temizle_metin=False):
        if res.get("yetkisiz"):
            self.oturum_doldu()
            return
        if res.get("basarili"):
            self.bell()
            if temizle_metin and hasattr(self, "txt_duyuru") and self.txt_duyuru.winfo_exists():
                self.txt_duyuru.delete("1.0", "end")
            if isinstance(res.get("duyurular"), list):
                self.aktif_duyurular = res["duyurular"]
                self.aktif_duyuru = self.aktif_duyurular[0] if self.aktif_duyurular else None
                self._duyuru_listesini_doldur()
            self.lbl_duyuru_durum.configure(text=ok_mesaj, text_color="#166534")
            self.verileri_cek_arkaplan()
        else:
            self.lbl_duyuru_durum.configure(text=f"❌ {res.get('hata', 'İşlem başarısız')}", text_color="#DC2626")

    # -----------------------------------------------------------------------
    # BULUTTAN CANLI VERİ ÇEKME & CANLI RADAR
    # -----------------------------------------------------------------------
    def verileri_cek_arkaplan(self):
        if not self.aktif_kullanici or not self.token or self._cekiliyor:
            return
        self._cekiliyor = True
        mevcut_token = self.token
        threading.Thread(target=self._verileri_cek_islem, args=(mevcut_token,), daemon=True).start()

    def _verileri_cek_islem(self, istek_token):
        try:
            veri = api_get({"islem": "durum_getir", "token": istek_token})
            self.after(0, lambda: self._veri_sonucu_isle(istek_token, veri))
        finally:
            self._cekiliyor = False

    def _veri_sonucu_isle(self, istek_token, veri):
        if not self.aktif_kullanici or self.token != istek_token:
            return

        self._saat_durumunu_guncelle()

        if veri.get("yetkisiz") is True:
            self.oturum_doldu()
            return

        if veri.get("basarili") is True:
            self._gelen_veriyi_uygula(veri)
        else:
            hata = veri.get("hata") or "Veri alınamadı."
            if hasattr(self, "lbl_baglanti_durum") and self.lbl_baglanti_durum.winfo_exists():
                self.lbl_baglanti_durum.configure(text=f"⚠️ {hata}", text_color="#DC2626")

    def _gelen_veriyi_uygula(self, veri):
        self.tum_ogrenciler = veri.get("ogrenciler", []) or []
        self.servisler = veri.get("servisler", []) or []
        self.nobetciler = veri.get("nobetciler", []) or []
        self.gunluk_durum = veri.get("gunlukDurum", {}) or {}
        self.aktif_duyuru = veri.get("duyuru", None)
        raw_duyurular = veri.get("duyurular", None)
        if isinstance(raw_duyurular, list):
            self.aktif_duyurular = [d for d in raw_duyurular if isinstance(d, dict) and d.get("metin")]
        elif isinstance(self.aktif_duyuru, dict) and self.aktif_duyuru.get("metin"):
            self.aktif_duyurular = [self.aktif_duyuru]
        else:
            self.aktif_duyurular = []
        self.guvenlik_uyarilari = veri.get("guvenlikUyarilari", []) or []
        if isinstance(veri.get("saatAyarlari"), dict):
            self.saat_ayarlari = veri["saatAyarlari"]
            if not self._saat_formu_dolduruldu:
                self._saat_formu_dolduruldu = True
                self._saat_formunu_doldur()

        son_acil = veri.get("sonAcilDurum", None)

        saat_now = datetime.now(TR_TZ).strftime("%H:%M:%S")
        if hasattr(self, "lbl_baglanti_durum") and self.lbl_baglanti_durum.winfo_exists():
            self.lbl_baglanti_durum.configure(
                text=f"🟢 Canlı bağlı • Son güncelleme: {saat_now}",
                text_color="#166534",
            )

        self._saat_durumunu_guncelle()
        self.arayuzu_guncelle()

        # 08:05 / 18:05 Serviste Unutulan Öğrenci Alarmı
        if len(self.guvenlik_uyarilari) > self._son_guvenlik_sayisi:
            self.bell()
        self._son_guvenlik_sayisi = len(self.guvenlik_uyarilari)

        # AKILLI ACİL DURUM ALARMI
        if isinstance(son_acil, dict):
            acil_id = son_acil.get("id", 0)
            if acil_id != self.susturulan_acil_id and acil_id != self.gosterilen_acil_id:
                self.gosterilen_acil_id = acil_id
                self.acil_durum_alarm_ver(son_acil)

    def acil_durum_alarm_ver(self, acil):
        self.bell()
        self.acil_durum_bari.pack(fill="x", padx=16, pady=(3, 0), before=self.tabview)
        self.lbl_acil_metin.configure(
            text=f"🚨 ACİL DURUM İHBARI: {acil.get('plaka')} — {acil.get('adSoyad')} ({acil.get('sinif')}) yardım istedi! Saat: {acil.get('saat')}"
        )

        for w in self.acil_durum_bari.winfo_children():
            if isinstance(w, ctk.CTkButton):
                w.destroy()

        if self.aktif_acil_pencere is not None:
            try:
                if self.aktif_acil_pencere.winfo_exists():
                    self.aktif_acil_pencere.destroy()
            except Exception:
                pass

        pencere = ctk.CTkToplevel(self)
        self.aktif_acil_pencere = pencere
        pencere.title("🚨 ACİL DURUM ALARMI!")
        pencere.geometry("460x280")
        pencere.attributes("-topmost", True)
        pencere.configure(fg_color="#FEF2F2")

        def alarm_tamamen_kapat():
            self.susturulan_acil_id = acil.get("id", 0)
            if self.acil_durum_bari.winfo_exists():
                self.acil_durum_bari.pack_forget()
            if pencere.winfo_exists():
                pencere.destroy()
            self.aktif_acil_pencere = None

        pencere.protocol("WM_DELETE_WINDOW", alarm_tamamen_kapat)

        ctk.CTkButton(
            self.acil_durum_bari,
            text="✕ Kapat",
            width=65,
            height=26,
            fg_color="#DC2626",
            hover_color="#B91C1C",
            text_color="white",
            font=ctk.CTkFont(size=11, weight="bold"),
            command=alarm_tamamen_kapat,
        ).pack(side="right", padx=10, pady=6)

        ctk.CTkLabel(
            pencere,
            text="🚨 ACİL DURUM İHBARI!",
            font=ctk.CTkFont(size=18, weight="bold"),
            text_color="#DC2626",
        ).pack(pady=(15, 6))
        ctk.CTkLabel(
            pencere,
            text=(
                f"Öğrenci: {acil.get('adSoyad')} ({acil.get('sinif')})\n"
                f"Servis Plakası: {acil.get('plaka')}\n"
                f"Durak: {acil.get('koy')}\n"
                f"Zaman: {acil.get('saat')}"
            ),
            font=ctk.CTkFont(size=13, weight="bold"),
            text_color="#1E293B",
        ).pack(pady=8)

        ctk.CTkButton(
            pencere,
            text="Tamam, Bilgim Var (Alarmı Sustur)",
            fg_color="#DC2626",
            hover_color="#B91C1C",
            text_color="white",
            height=36,
            command=alarm_tamamen_kapat,
        ).pack(pady=12)

    def _genel_ozet_guncelle(self):
        if not hasattr(self, "lbl_genel_ozet") or not self.lbl_genel_ozet.winfo_exists():
            return
        toplam = len(self.tum_ogrenciler)
        serviste = sum(1 for o in self.tum_ogrenciler if o.get("durum") == "serviste")
        okulda = sum(1 for o in self.tum_ogrenciler if int(o.get("adim", 0) or 0) == 2)
        eve = sum(1 for o in self.tum_ogrenciler if int(o.get("adim", 0) or 0) >= 4)
        izinli = sum(1 for o in self.tum_ogrenciler if (o.get("izinli") or ""))
        beklenen = sum(
            1 for o in self.tum_ogrenciler if int(o.get("adim", 0) or 0) == 0 and not (o.get("izinli") or "")
        )

        raw_sd = self.gunluk_durum.get("servisDurumlari", {}) or {}
        norm_sd = {normalize_plaka(k): v for k, v in raw_sd.items() if isinstance(v, dict)}
        gelen_servis = sum(
            1 for s in self.servisler if norm_sd.get(normalize_plaka(s.get("plaka", "")), {}).get("sabahGeldi", "")
        )

        self.lbl_genel_ozet.configure(
            text=(
                f"Tüm Okul ({toplam})  •  🟢 Serviste: {serviste}  |  🔵 Okulda: {okulda}  |  ✅ Eve: {eve}  "
                f"|  📋 İzinli: {izinli}  |  🟠 Beklenen: {beklenen}  |  🚌 Gelen: {gelen_servis}/{len(self.servisler)}"
            )
        )

    def arayuzu_guncelle(self):
        if not self.aktif_kullanici:
            return

        # 1. Nöbetçi Öğretmen Durumu
        ogr_gorevde = self.gunluk_durum.get("ogretmenGorevde", False)
        ogr_saat = self.gunluk_durum.get("ogretmenGorevSaati", "")
        ogr_ad = self.gunluk_durum.get("ogretmenAdi", "Nöbetçi")

        if ogr_gorevde:
            self.nobetci_bari.configure(fg_color="#DCFCE7", border_color="#86EFAC")
            self.lbl_nobetci_durum.configure(
                text=f"🟢 NÖBETÇİ ÖĞRETMEN: {ogr_ad} — Okulda, Görev Başında! (Saat: {ogr_saat})",
                text_color="#166534",
            )
        else:
            self.nobetci_bari.configure(fg_color="#FEF3C7", border_color="#FDE68A")
            self.lbl_nobetci_durum.configure(
                text="🔴 NÖBETÇİ ÖĞRETMEN: Henüz göreve başlama bildirimi yapmadı!",
                text_color="#9A3412",
            )

        # 2. Aktif Duyuru Bandı + Yönetim Listesi
        self._duyuru_hedef_seceneklerini_guncelle()
        self._duyuru_listesini_doldur()
        if self.aktif_duyurular:
            son_d = self.aktif_duyurular[0]
            acil_mi = any(d.get("onem") == "acil" for d in self.aktif_duyurular)
            hedef = str(son_d.get("hedef", "TUM") or "TUM")
            hedef_ek = "TÜM OKUL" if hedef.upper() == "TUM" else hedef
            ek_sayi = f"  (+{len(self.aktif_duyurular) - 1} aktif duyuru)" if len(self.aktif_duyurular) > 1 else ""
            self.duyuru_bari.configure(
                fg_color="#FEE2E2" if acil_mi else "#DBEAFE",
                border_color="#EF4444" if acil_mi else "#3B82F6",
            )
            self.lbl_duyuru_metin.configure(
                text=f"📢 DUYURU [{hedef_ek}] ({son_d.get('saat', '')}): {son_d.get('metin')}{ek_sayi}",
                text_color="#991B1B" if acil_mi else "#1E3A8A",
            )
            if not self.duyuru_bari.winfo_ismapped():
                self.duyuru_bari.pack(fill="x", padx=16, pady=(3, 0), before=self.tabview)
        else:
            if self.duyuru_bari.winfo_ismapped():
                self.duyuru_bari.pack_forget()

        # 3. 08:05 / 18:05 Güvenlik Alarm Bandı
        if self.guvenlik_uyarilari:
            isimler = ", ".join(f"{u.get('adSoyad')} ({u.get('plaka')})" for u in self.guvenlik_uyarilari[:4])
            ek = f" ve +{len(self.guvenlik_uyarilari) - 4} kişi daha" if len(self.guvenlik_uyarilari) > 4 else ""
            self.lbl_guvenlik_metin.configure(
                text=f"⚠️ SERVİSTEN İNMEYEN ÖĞRENCİ ALARMI ({len(self.guvenlik_uyarilari)}): {isimler}{ek}"
            )
            if not self.guvenlik_bari.winfo_ismapped():
                self.guvenlik_bari.pack(fill="x", padx=16, pady=(3, 0), before=self.tabview)
        else:
            if self.guvenlik_bari.winfo_ismapped():
                self.guvenlik_bari.pack_forget()

        self._genel_ozet_guncelle()

        if not self.servisler:
            for widget in self.plaka_bar.winfo_children():
                widget.destroy()
            self.lbl_sofor_bilgi.configure(text="Kayıtlı servis bulunamadı.")
            for widget in self.liste_cerceve.winfo_children():
                widget.destroy()
            return

        mevcut_norm_plakalar = [normalize_plaka(s.get("plaka", "")) for s in self.servisler]
        if not self.secili_plaka or normalize_plaka(self.secili_plaka) not in mevcut_norm_plakalar:
            self.secili_plaka = self.servisler[0].get("plaka", "")

        self.listeyi_doldur(zorla=False)

    def plaka_sec(self, plaka):
        self.secili_plaka = plaka
        self._son_render_imzasi = None
        self.listeyi_doldur(zorla=True)

    def _adim_rozeti(self, adim, saat, izinli, durum=""):
        if izinli == "TUM_GUN":
            return "📋 İzinli (Tüm Gün)", "#5B21B6"
        if izinli == "SABAH" and adim < 2:
            return "📋 İzinli (Sabah)", "#5B21B6"
        if izinli == "AKSAM" and adim >= 2 and adim < 4:
            return "📋 İzinli (Akşam)", "#5B21B6"
        s_ek = f" ({saat})" if saat else ""
        if durum == "gelmedi":
            return f"❌ Gelmedi (Sabah Yok){s_ek}", "#B91C1C"
        if durum == "aksam_gelmedi":
            return f"❌ Akşam Binmedi (Yok){s_ek}", "#B91C1C"
        if adim == 1:
            return f"1. Sabah Bindi{s_ek}", "#0369A1"
        if adim == 2:
            return f"2. Okulda İndi{s_ek}", "#C2410C"
        if adim == 3:
            return f"3. Akşam Bindi{s_ek}", "#15803D"
        if adim >= 4:
            return f"4. Köyde İndi{s_ek}", "#0F766E"
        return "Henüz Binmedi", "#64748B"

    def _siradaki_islem_bilgi(self, adim):
        if adim == 0:
            return "1. Sabah Bindi", "SABAH BİNDİ", "#15803D"
        if adim == 1:
            return "2. Okula İndi", "SABAH İNDİ", "#0284C7"
        if adim == 2:
            return "3. Akşam Bindi", "AKŞAM BİNDİ", "#15803D"
        if adim == 3:
            return "4. Köyde İndi", "AKŞAM İNDİ", "#0F766E"
        return "TAMAM", "", "#64748B"

    def listeyi_doldur(self, zorla=False):
        norm_p = normalize_plaka(self.secili_plaka)
        raw_servis_durumlari = self.gunluk_durum.get("servisDurumlari", {}) or {}
        norm_durumlar = {normalize_plaka(k): v for k, v in raw_servis_durumlari.items() if isinstance(v, dict)}

        imza = json.dumps(
            {
                "secili": norm_p,
                "arama": self.arama_metni.lower(),
                "servisler": self.servisler,
                "ogrenciler": self.tum_ogrenciler,
                "nobetciler": self.nobetciler,
                "durumlar": norm_durumlar,
                "islem": self._islem_yapiliyor,
            },
            sort_keys=True,
            ensure_ascii=False,
        )
        if not zorla and imza == self._son_render_imzasi:
            return
        self._son_render_imzasi = imza

        # Servis ve Nöbetçi Yönetim Listelerini de güncel tut
        self._servis_yonetim_listesini_doldur()
        self._nobetci_yonetim_listesini_doldur()

        # Plaka Butonları
        for widget in self.plaka_bar.winfo_children():
            widget.destroy()

        for s in self.servisler:
            plaka = s.get("plaka", "")
            p_norm = normalize_plaka(plaka)
            secili_mi = p_norm == norm_p
            sd = norm_durumlar.get(p_norm, {})
            uyari_ikon = "⚠️ " if sd.get("soforUyarisi") else ""
            sayim_bekliyor = bool(sd.get("soforSayimSaat")) and not bool(sd.get("aksamHareket"))
            durum_ikon = (
                "🚀 "
                if sd.get("aksamHareket")
                else ("✋ " if sayim_bekliyor else ("🏁 " if sd.get("sabahTamam") else ("✅ " if sd.get("sabahGeldi") else "")))
            )
            ctk.CTkButton(
                self.plaka_bar,
                text=f"{uyari_ikon}{durum_ikon}{plaka}",
                fg_color="#0F766E"
                if secili_mi
                else ("#FEF3C7" if (sd.get("soforUyarisi") or sayim_bekliyor) else "#E2E8F0"),
                text_color="white" if secili_mi else "#334155",
                hover_color="#115E59",
                width=126,
                command=lambda p=plaka: self.plaka_sec(p),
            ).pack(side="left", padx=4)

        for widget in self.liste_cerceve.winfo_children():
            widget.destroy()

        secili_servis = next(
            (s for s in self.servisler if normalize_plaka(s.get("plaka", "")) == norm_p),
            None,
        )
        if not secili_servis:
            return

        self.lbl_sofor_bilgi.configure(
            text=(
                f"{secili_servis.get('hatAdi', '')}   |   "
                f"Şoför: {secili_servis.get('soforAdi', '')} ({secili_servis.get('soforTel', '-')})   |   "
                f"Güzergah: {secili_servis.get('guzergah', '')}"
            )
        )

        durum = norm_durumlar.get(norm_p, {})
        sofor_uyari = durum.get("soforUyarisi", "")
        sofor_uyari_tur = durum.get("soforUyariTuru", "")
        sofor_uyari_saat = durum.get("soforUyariSaati", "")
        if sofor_uyari:
            ariza_mi = sofor_uyari_tur == "ARIZA"
            self.sofor_uyari_kutu.configure(
                fg_color="#FEE2E2" if ariza_mi else "#FEF3C7",
                border_color="#DC2626" if ariza_mi else "#F59E0B",
            )
            self.lbl_sofor_uyari.configure(
                text=f"{'🔧 ŞOFÖR ARIZA BİLDİRİMİ' if ariza_mi else '⚠️ ŞOFÖR GECİKME BİLDİRİMİ'} ({sofor_uyari_saat}): {sofor_uyari}",
                text_color="#991B1B" if ariza_mi else "#92400E",
            )
            if not self.sofor_uyari_kutu.winfo_ismapped():
                self.sofor_uyari_kutu.pack(fill="x", padx=10, pady=2, before=self.asama_kutu)
        else:
            if self.sofor_uyari_kutu.winfo_ismapped():
                self.sofor_uyari_kutu.pack_forget()

        s_geldi = durum.get("sabahGeldi", "")
        s_tamam = durum.get("sabahTamam", "")
        a_hareket = durum.get("aksamHareket", "")
        s_sayim_saat = durum.get("soforSayimSaat", "")
        s_sayim_not = durum.get("soforSayimNot", "")

        self.lbl_sabah_geldi.configure(
            text=f"1. Sabah Okulda: ✅ {s_geldi}" if s_geldi else "1. Sabah Okula Geliş: ⏳ Bekleniyor",
            text_color="#166534" if s_geldi else "#64748B",
        )
        if s_tamam:
            self.lbl_sabah_tamam.configure(text=f"2. Sabah Kabulü: 🏁 {s_tamam}", text_color="#075985")
            self.btn_sabah_tamam_onay.configure(state="disabled", text="🏁 Sabah Bitti", fg_color="#94A3B8")
        else:
            self.lbl_sabah_tamam.configure(text="2. Sabah İndirme: ⏳ Devam Ediyor", text_color="#64748B")
            self.btn_sabah_tamam_onay.configure(
                state="disabled" if self._islem_yapiliyor else "normal",
                text="🏁 Sabah İndirmeyi Bitir",
                fg_color="#0284C7",
            )
        if a_hareket:
            self.lbl_aksam_hareket.configure(
                text=f"3. Akşam Çıkış: 🚀 {a_hareket}",
                text_color="#166534",
            )
        elif s_sayim_saat:
            self.lbl_aksam_hareket.configure(
                text=f"3. Akşam Çıkış: ✋ Şoför Sayım Tamam ({s_sayim_saat}) — QR Onay Bekliyor",
                text_color="#B45309",
            )
        else:
            self.lbl_aksam_hareket.configure(
                text="3. Akşam Çıkış: ⏳ Bekleniyor",
                text_color="#64748B",
            )

        servis_ogrencileri = [o for o in self.tum_ogrenciler if normalize_plaka(o.get("plaka", "")) == norm_p]

        serviste = sum(1 for o in servis_ogrencileri if o.get("durum") == "serviste")
        okulda = sum(1 for o in servis_ogrencileri if int(o.get("adim", 0) or 0) == 2)
        eve_ulasti = sum(1 for o in servis_ogrencileri if int(o.get("adim", 0) or 0) >= 4)
        izinli_say = sum(1 for o in servis_ogrencileri if (o.get("izinli") or ""))
        bekleyen = sum(
            1 for o in servis_ogrencileri if int(o.get("adim", 0) or 0) == 0 and not (o.get("izinli") or "")
        )

        self.lbl_sayac_binen.configure(text=f"🟢 Serviste: {serviste}")
        self.lbl_sayac_inen.configure(text=f"🔵 Okulda: {okulda}")
        self.lbl_sayac_eve.configure(text=f"✅ Eve Ulaştı: {eve_ulasti}")
        self.lbl_sayac_izinli.configure(text=f"📋 İzinli: {izinli_say}")
        self.lbl_sayac_bekleyen.configure(text=f"🟠 Beklenen: {bekleyen}")

        if self.arama_metni:
            q = self.arama_metni.lower()
            gosterilecek = [
                o
                for o in self.tum_ogrenciler
                if q in str(o.get("okulNo", "")).lower() or q in str(o.get("adSoyad", "")).lower()
            ]
        else:
            gosterilecek = servis_ogrencileri

        if not gosterilecek:
            ctk.CTkLabel(
                self.liste_cerceve,
                text="Eşleşen öğrenci bulunamadı." if self.arama_metni else "Bu servise kayıtlı öğrenci bulunmamaktadır.",
                font=ctk.CTkFont(size=12),
                text_color="#64748B",
            ).pack(pady=24)
            return

        for ogr in gosterilecek:
            adim = int(ogr.get("adim", 0) or 0)
            saat = str(ogr.get("saat", "") or "")
            izinli = str(ogr.get("izinli", "") or "")
            durum_str = ogr.get("durum", "binmedi")
            ikon = (
                "📋"
                if izinli
                else ("🟢" if durum_str == "serviste" else ("✅" if adim >= 4 else ("🔵" if durum_str == "indi" else "⚪")))
            )

            kart_bg = (
                "#F5F3FF"
                if izinli
                else (
                    "#F0F9FF"
                    if adim == 1
                    else ("#FFF7ED" if adim == 2 else ("#F0FDF4" if adim == 3 else ("#CCFBF1" if adim >= 4 else "#FFFFFF")))
                )
            )

            kart = ctk.CTkFrame(
                self.liste_cerceve,
                fg_color=kart_bg,
                border_color="#C4B5FD" if izinli else "#CBD5E1",
                border_width=1,
                corner_radius=8,
                height=44,
            )
            kart.pack(fill="x", pady=2, padx=4)

            ctk.CTkLabel(kart, text=ikon).pack(side="left", padx=(8, 4))
            ctk.CTkLabel(
                kart,
                text=ogr.get("adSoyad", ""),
                font=ctk.CTkFont(size=12, weight="bold"),
                text_color="#1E293B",
            ).pack(side="left", padx=4)

            plaka_ek = f" | {ogr.get('plaka')}" if self.arama_metni else ""
            ctk.CTkLabel(
                kart,
                text=f"No:{ogr.get('okulNo')} | {ogr.get('sinif')} | {ogr.get('koyDurak')}{plaka_ek}",
                font=ctk.CTkFont(size=10),
                text_color="#475569",
            ).pack(side="left", padx=4)

            rozet_metin, rozet_renk = self._adim_rozeti(adim, saat, izinli, ogr.get("durum", ""))
            ctk.CTkLabel(
                kart,
                text=rozet_metin,
                font=ctk.CTkFont(size=10, weight="bold"),
                text_color=rozet_renk,
            ).pack(side="left", padx=6)

            # Sağdaki Aksiyon Butonları
            ctk.CTkButton(
                kart,
                text="🗑️",
                fg_color="#FEE2E2",
                hover_color="#FECACA",
                text_color="#B91C1C",
                width=28,
                height=24,
                command=lambda o=ogr: self.ogrenci_sil_onay(o),
            ).pack(side="right", padx=(2, 6), pady=4)

            ctk.CTkButton(
                kart,
                text="✏️",
                fg_color="#E0F2FE",
                hover_color="#BAE6FD",
                text_color="#0369A1",
                width=28,
                height=24,
                command=lambda o=ogr: self.ogrenci_duzenle_modal(o),
            ).pack(side="right", padx=2, pady=4)

            veli_tel = str(ogr.get("veliTel", "-") or "-")
            ctk.CTkButton(
                kart,
                text="📞 Veli",
                fg_color="#DCFCE7",
                hover_color="#BBF7D0",
                text_color="#166534",
                font=ctk.CTkFont(size=10, weight="bold"),
                width=62,
                height=24,
                command=lambda t=veli_tel: webbrowser.open(f"tel:{t}"),
            ).pack(side="right", padx=2, pady=4)

            # İzinli Butonu (Sadece İdare / Öğretmen!)
            ctk.CTkButton(
                kart,
                text="İzin Kaldır" if izinli else "📋 İzinli",
                fg_color="#7C3AED" if izinli else "#EDE9FE",
                hover_color="#6D28D9" if izinli else "#DDD6FE",
                text_color="white" if izinli else "#5B21B6",
                font=ctk.CTkFont(size=10, weight="bold"),
                width=72,
                height=24,
                state="disabled" if self._islem_yapiliyor else "normal",
                command=lambda o=ogr, iz=izinli: (
                    self.yonetici_ogrenci_islem(o, "OGRENCI_IZIN_KALDIR") if iz else self.izinli_secim_modal(o)
                ),
            ).pack(side="right", padx=2, pady=4)

            if adim > 0:
                ctk.CTkButton(
                    kart,
                    text="↩️",
                    fg_color="#E2E8F0",
                    hover_color="#CBD5E1",
                    text_color="#334155",
                    width=28,
                    height=24,
                    state="disabled" if self._islem_yapiliyor else "normal",
                    command=lambda o=ogr: self.yonetici_ogrenci_islem(o, "ADIM_SIFIRLA"),
                ).pack(side="right", padx=2, pady=4)

            if adim < 4 and izinli != "TUM_GUN":
                btn_metin, islem_kodu, btn_renk = self._siradaki_islem_bilgi(adim)
                ctk.CTkButton(
                    kart,
                    text=btn_metin,
                    fg_color=btn_renk,
                    hover_color="#0F766E",
                    text_color="white",
                    font=ctk.CTkFont(size=10, weight="bold"),
                    width=96,
                    height=24,
                    state="disabled" if self._islem_yapiliyor else "normal",
                    command=lambda o=ogr, ik=islem_kodu: self.yonetici_ogrenci_islem(o, ik),
                ).pack(side="right", padx=2, pady=4)

    # -----------------------------------------------------------------------
    # İZİNLİ SEÇİM + CRUD MODALLARI (ÖĞRENCİ / SERVİS / NÖBETÇİ)
    # -----------------------------------------------------------------------
    def izinli_secim_modal(self, ogr):
        win = ctk.CTkToplevel(self)
        win.title(f"İzinli İşaretle — {ogr.get('adSoyad')}")
        win.geometry("360x230")
        win.attributes("-topmost", True)
        win.configure(fg_color="#FFFFFF")

        ctk.CTkLabel(
            win,
            text=f"📋 {ogr.get('adSoyad')} ({ogr.get('sinif')})",
            font=ctk.CTkFont(size=14, weight="bold"),
            text_color="#5B21B6",
        ).pack(pady=(16, 4))
        ctk.CTkLabel(
            win, text="İzin kapsamını seçiniz (sadece idare yetkilidir):", font=ctk.CTkFont(size=11), text_color="#64748B"
        ).pack(pady=(0, 12))

        for etiket, tur in [
            ("Tüm Gün İzinli (Sabah + Akşam Binmeyecek)", "TUM_GUN"),
            ("Sadece Sabah İzinli (Velisi Getirecek)", "SABAH"),
            ("Sadece Akşam İzinli (Velisi Alacak)", "AKSAM"),
        ]:
            ctk.CTkButton(
                win,
                text=etiket,
                fg_color="#6D28D9",
                hover_color="#5B21B6",
                text_color="white",
                width=310,
                height=34,
                command=lambda t=tur: (win.destroy(), self.yonetici_ogrenci_islem(ogr, "OGRENCI_IZINLI", {"izinTuru": t})),
            ).pack(pady=4)

    def ogrenci_duzenle_modal(self, ogr):
        win = ctk.CTkToplevel(self)
        win.title(f"Öğrenci Düzenle — {ogr.get('adSoyad')}")
        win.geometry("460x470")
        win.attributes("-topmost", True)
        win.configure(fg_color="#FFFFFF")

        ctk.CTkLabel(
            win, text="✏️ Öğrenci Bilgilerini Güncelle", font=ctk.CTkFont(size=15, weight="bold"), text_color="#0F766E"
        ).pack(pady=(12, 8))

        g = ctk.CTkFrame(win, fg_color="transparent")
        g.pack(padx=20, pady=4, fill="both", expand=True)

        kutular = {}
        for idx, (etiket, key) in enumerate([
            ("Okul No:", "okulNo"),
            ("Ad Soyad:", "adSoyad"),
            ("Sınıf:", "sinif"),
            ("Köy / Durak:", "koyDurak"),
            ("Servis Plakası:", "plaka"),
            ("Veli Telefonu:", "veliTel"),
            ("Öğrenci Telefonu:", "ogrenciTel"),
            ("Giriş Şifresi:", "sifre"),
        ]):
            ctk.CTkLabel(g, text=etiket, font=ctk.CTkFont(size=11, weight="bold"), text_color="#0F172A").grid(
                row=idx, column=0, sticky="e", padx=8, pady=5
            )
            e = ctk.CTkEntry(g, width=250, fg_color="#F1F5F9", border_color="#94A3B8")
            e.insert(0, str(ogr.get(key, "") or ""))
            e.grid(row=idx, column=1, sticky="w", padx=8, pady=5)
            kutular[key] = e

        def kaydet():
            paket = {
                "token": self.token,
                "islem": "OGRENCI_GUNCELLE",
                "eskiOkulNo": ogr.get("okulNo", ""),
            }
            for k, ent in kutular.items():
                paket[k] = ent.get().strip()
            win.destroy()
            self._genel_post_gonder(paket, f"{paket['adSoyad']} güncellendi")

        ctk.CTkButton(
            win, text="💾 Değişiklikleri Kaydet", fg_color="#0F766E", hover_color="#115E59", width=260, height=36, command=kaydet
        ).pack(pady=(6, 14))

    def ogrenci_sil_onay(self, ogr):
        if not messagebox.askyesno(
            "Öğrenci Sil",
            f"{ogr.get('adSoyad')} (No: {ogr.get('okulNo')}) adlı öğrenciyi sistemden kalıcı olarak silmek istiyor musunuz?",
        ):
            return
        self._genel_post_gonder(
            {"token": self.token, "islem": "OGRENCI_SIL", "okulNo": ogr.get("okulNo", "")},
            f"{ogr.get('adSoyad')} silindi",
        )

    def _servis_yonetim_listesini_doldur(self):
        if not hasattr(self, "servis_yonetim_liste") or not self.servis_yonetim_liste.winfo_exists():
            return
        for w in self.servis_yonetim_liste.winfo_children():
            w.destroy()
        for s in self.servisler:
            kart = ctk.CTkFrame(
                self.servis_yonetim_liste, fg_color="#FFFFFF", border_color="#CBD5E1", border_width=1, corner_radius=8
            )
            kart.pack(fill="x", pady=3, padx=4)
            ctk.CTkLabel(
                kart,
                text=f"🚌 {s.get('plaka')} — {s.get('hatAdi', '')}",
                font=ctk.CTkFont(size=12, weight="bold"),
                text_color="#0F172A",
            ).pack(side="left", padx=10, pady=8)
            ctk.CTkLabel(
                kart,
                text=f"{s.get('soforAdi', '')} ({s.get('soforTel', '-')}) | {s.get('guzergah', '')}",
                font=ctk.CTkFont(size=11),
                text_color="#475569",
            ).pack(side="left", padx=6)

            ctk.CTkButton(
                kart,
                text="🗑️ Sil",
                fg_color="#FEE2E2",
                hover_color="#FECACA",
                text_color="#B91C1C",
                width=55,
                height=26,
                command=lambda srv=s: self.servis_sil_onay(srv),
            ).pack(side="right", padx=(3, 8))
            ctk.CTkButton(
                kart,
                text="✏️ Düzenle",
                fg_color="#E0F2FE",
                hover_color="#BAE6FD",
                text_color="#0369A1",
                width=75,
                height=26,
                command=lambda srv=s: self.servis_duzenle_modal(srv),
            ).pack(side="right", padx=3)
            ctk.CTkButton(
                kart,
                text="🖨️ QR Etiket",
                fg_color="#ECFDF5",
                hover_color="#D1FAE5",
                text_color="#0F766E",
                width=88,
                height=26,
                command=lambda srv=s: self.servis_qr_etiket_ac([srv], cift_kopya=True),
            ).pack(side="right", padx=3)

    def servis_qr_etiket_ac(self, servis_listesi, cift_kopya=True):
        """Araç camına yapıştırılmaya hazır kurumsal QR etiket sayfasını üretip tarayıcıda açar."""
        if not servis_listesi:
            messagebox.showwarning("Uyarı", "QR etiketi oluşturulacak kayıtlı servis bulunamadı.")
            return

        kartlar_html = []
        # Tek servis seçiliyse varsayılan olarak 2 adet (1 Ön Cam + 1 Torpido Yedek) üretilir;
        # ekrandaki düğmeyle tek/çift arasında anında geçiş yapılabilir.
        etiket_ogeleri = []
        for s in servis_listesi:
            etiket_ogeleri.append((s, "ÖN / YAN CAM ETİKETİ"))
            if cift_kopya and len(servis_listesi) == 1:
                etiket_ogeleri.append((s, "YEDEK ETİKET (TORPİDO)"))

        for idx, (s, kopya_notu) in enumerate(etiket_ogeleri):
            plaka_raw = str(s.get("plaka", "") or "").strip().upper()
            norm_p = normalize_plaka(plaka_raw)
            if not norm_p:
                continue
            hat = _html.escape(str(s.get("hatAdi", "") or "Taşımalı Servis Hattı").strip())
            guzergah = _html.escape(str(s.get("guzergah", "") or "Balsuyu MTAL Güzergahı").strip())
            sofor = _html.escape(str(s.get("soforAdi", "") or "-").strip())
            plaka_esc = _html.escape(plaka_raw)
            qr_data = f"BALSUYU_SERVIS_{norm_p}"
            qr_img = f"https://api.qrserver.com/v1/create-qr-code/?size=520x520&margin=12&ecc=H&data={qr_data}"
            yedek_cls = " yedek-kart" if (cift_kopya and len(servis_listesi) == 1 and idx == 1) else ""

            kartlar_html.append(f"""
            <article class="sticker{yedek_cls}">
              <div class="cut-hint">✂️ KESİM ÇİZGİSİ • ARAÇ CAMI İÇ KISMINA YAPIŞTIRINIZ • {_html.escape(kopya_notu)}</div>
              <header class="st-head">
                <div class="meb-badge">MEB</div>
                <div class="st-org">
                  <div class="org-top">T.C. MİLLÎ EĞİTİM BAKANLIĞI</div>
                  <div class="org-school">BALSUYU MESLEKİ VE TEKNİK ANADOLU LİSESİ</div>
                  <div class="org-sys">AKILLI TAŞIMALI SERVİS TAKİP SİSTEMİ</div>
                </div>
              </header>

              <div class="qr-stage">
                <div class="qr-frame">
                  <span class="corner tl"></span><span class="corner tr"></span>
                  <span class="corner bl"></span><span class="corner br"></span>
                  <img src="{qr_img}" alt="Servis QR Kodu — {plaka_esc}">
                </div>
                <div class="qr-code-id">DOĞRULAMA KODU: {qr_data}</div>
              </div>

              <div class="plate-wrap">
                <div class="plate-lbl">RESMİ SERVİS ARAÇ PLAKASI</div>
                <div class="tr-plate">
                  <div class="tr-blue"><span>TR</span></div>
                  <div class="tr-num">{plaka_esc}</div>
                </div>
              </div>

              <div class="info-grid">
                <div class="info-cell"><small>HAT ADI</small><strong>{hat}</strong></div>
                <div class="info-cell"><small>GÜZERGAH</small><strong>{guzergah}</strong></div>
                <div class="info-cell"><small>SERVİS KAPTANI</small><strong>{sofor}</strong></div>
              </div>

              <div class="st-guide">
                <div>📷 <strong>Nöbetçi Öğretmen:</strong> Sabah Geliş ve Akşam Hareket onayı için bu QR kodu okutunuz.</div>
                <div>🛡️ <strong>Yedek Güvence:</strong> Etiket zarar görürse şoför uygulamasındaki <em>"QR Oluştur"</em> ekranını kullanınız.</div>
              </div>

              <footer class="st-foot">
                <div class="brand-main">ARSLANOĞLU GROUP YAZILIM SİSTEMLERİ</div>
                <div class="brand-sub">Resmi Araç Kimlik &amp; Yoklama Etiketi • KVKK &amp; MEB Uyumlu</div>
              </footer>
            </article>""")

        sayfa_baslik = (
            f"Servis QR Etiket — {servis_listesi[0].get('plaka', '')}"
            if len(servis_listesi) == 1
            else f"Balsuyu MTAL — Tüm Servis QR Etiketleri ({len(servis_listesi)} Araç)"
        )
        cift_buton_html = (
            '<button class="tb-btn" id="btnToggle" onclick="toggleYedek()">📄 Sadece 1 Adet Göster</button>'
            if (cift_kopya and len(servis_listesi) == 1)
            else ""
        )

        html_doc = f"""<!DOCTYPE html>
<html lang="tr">
<head>
<meta charset="UTF-8">
<title>{_html.escape(sayfa_baslik)}</title>
<style>
  * {{ box-sizing: border-box; margin: 0; padding: 0; }}
  body {{
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Arial, sans-serif;
    background: #0F172A;
    color: #0F172A;
    padding: 20px;
  }}
  .toolbar {{
    max-width: 960px;
    margin: 0 auto 18px;
    background: #1E293B;
    border: 1.5px solid #D4AF37;
    border-radius: 14px;
    padding: 12px 18px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    flex-wrap: wrap;
    gap: 10px;
    color: #FFFFFF;
  }}
  .toolbar h1 {{ font-size: 14px; font-weight: 800; color: #FDE68A; }}
  .toolbar p {{ font-size: 11.5px; color: #CBD5E1; margin-top: 2px; }}
  .tb-actions {{ display: flex; gap: 8px; flex-wrap: wrap; }}
  .tb-btn {{
    padding: 9px 15px;
    border-radius: 10px;
    border: 1px solid rgba(255,255,255,0.25);
    background: rgba(255,255,255,0.08);
    color: #FFFFFF;
    font-size: 12.5px;
    font-weight: 800;
    cursor: pointer;
  }}
  .tb-btn.primary {{
    background: linear-gradient(135deg, #0F766E, #14B8A6);
    border: none;
  }}
  .sheet {{
    max-width: 960px;
    margin: 0 auto;
    display: grid;
    grid-template-columns: repeat(2, 1fr);
    gap: 18px;
    align-items: start;
  }}
  .sheet.single {{
    grid-template-columns: 1fr;
    max-width: 490px;
  }}
  .sheet.single .yedek-kart {{ display: none; }}
  .sticker {{
    background: #FFFFFF;
    border: 2.5px dashed #64748B;
    border-radius: 18px;
    padding: 14px;
    display: flex;
    flex-direction: column;
    gap: 11px;
    box-shadow: 0 18px 48px rgba(0,0,0,0.45);
    break-inside: avoid;
    page-break-inside: avoid;
  }}
  .cut-hint {{
    text-align: center;
    font-size: 9px;
    font-weight: 800;
    letter-spacing: 0.7px;
    color: #64748B;
    padding-bottom: 4px;
    border-bottom: 1px solid #E2E8F0;
  }}
  .st-head {{
    background: linear-gradient(135deg, #050E1E 0%, #0F172A 65%, #0A2E26 100%);
    border-radius: 13px;
    padding: 11px 13px;
    display: flex;
    align-items: center;
    gap: 11px;
    border-bottom: 3px solid #D4AF37;
    color: #FFFFFF;
  }}
  .meb-badge {{
    width: 42px;
    height: 42px;
    border-radius: 50%;
    background: #E30A17;
    border: 2.5px solid #FFFFFF;
    display: flex;
    align-items: center;
    justify-content: center;
    font-size: 12px;
    font-weight: 900;
    color: #FFFFFF;
    flex-shrink: 0;
  }}
  .org-top {{ font-size: 9.5px; font-weight: 800; color: #FDE68A; letter-spacing: 0.8px; }}
  .org-school {{ font-size: 12.5px; font-weight: 900; color: #FFFFFF; margin-top: 1px; line-height: 1.2; }}
  .org-sys {{ font-size: 9.5px; font-weight: 800; color: #5EEAD4; letter-spacing: 0.6px; margin-top: 2px; }}

  .qr-stage {{
    background: #F8FAFC;
    border: 2px solid #0F766E;
    border-radius: 14px;
    padding: 14px 12px 10px;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 8px;
  }}
  .qr-frame {{
    position: relative;
    padding: 12px;
    background: #FFFFFF;
    border-radius: 12px;
    border: 1.5px solid #CBD5E1;
  }}
  .qr-frame img {{
    width: 215px;
    height: 215px;
    display: block;
    image-rendering: pixelated;
  }}
  .corner {{
    position: absolute;
    width: 20px;
    height: 20px;
    border: 4px solid #0F766E;
  }}
  .corner.tl {{ top: -3px; left: -3px; border-right: none; border-bottom: none; border-radius: 8px 0 0 0; }}
  .corner.tr {{ top: -3px; right: -3px; border-left: none; border-bottom: none; border-radius: 0 8px 0 0; }}
  .corner.bl {{ bottom: -3px; left: -3px; border-right: none; border-top: none; border-radius: 0 0 0 8px; }}
  .corner.br {{ bottom: -3px; right: -3px; border-left: none; border-top: none; border-radius: 0 0 8px 0; }}
  .qr-code-id {{
    font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
    font-size: 10.5px;
    font-weight: 800;
    color: #0F766E;
    letter-spacing: 0.6px;
  }}

  .plate-wrap {{
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 4px;
  }}
  .plate-lbl {{
    font-size: 9.5px;
    font-weight: 900;
    color: #475569;
    letter-spacing: 1px;
  }}
  .tr-plate {{
    display: flex;
    align-items: stretch;
    width: 100%;
    border: 3.5px solid #0F172A;
    border-radius: 11px;
    overflow: hidden;
    background: #FFFFFF;
  }}
  .tr-blue {{
    width: 42px;
    background: #1D4ED8;
    color: #FFFFFF;
    font-weight: 900;
    font-size: 13px;
    display: flex;
    align-items: flex-end;
    justify-content: center;
    padding-bottom: 6px;
  }}
  .tr-num {{
    flex: 1;
    text-align: center;
    font-size: 30px;
    font-weight: 900;
    letter-spacing: 3.5px;
    color: #0F172A;
    padding: 5px 10px;
    line-height: 1.1;
  }}

  .info-grid {{
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: 6px;
  }}
  .info-cell {{
    background: #F1F5F9;
    border: 1px solid #CBD5E1;
    border-radius: 8px;
    padding: 6px 8px;
    text-align: center;
  }}
  .info-cell small {{
    display: block;
    font-size: 8.5px;
    font-weight: 900;
    color: #0F766E;
    letter-spacing: 0.5px;
  }}
  .info-cell strong {{
    display: block;
    font-size: 11px;
    font-weight: 800;
    color: #0F172A;
    margin-top: 2px;
    word-break: break-word;
  }}

  .st-guide {{
    background: #ECFDF5;
    border: 1px solid #6EE7B7;
    border-radius: 9px;
    padding: 7px 10px;
    font-size: 10px;
    color: #065F46;
    line-height: 1.45;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }}

  .st-foot {{
    background: linear-gradient(135deg, #050E1E 0%, #0F172A 100%);
    border-top: 3px solid #D4AF37;
    border-radius: 11px;
    padding: 9px 12px;
    text-align: center;
  }}
  .brand-main {{
    font-size: 12.5px;
    font-weight: 900;
    color: #FDE68A;
    letter-spacing: 1.1px;
  }}
  .brand-sub {{
    font-size: 9px;
    font-weight: 700;
    color: #94A3B8;
    margin-top: 2px;
  }}

  @media print {{
    * {{ -webkit-print-color-adjust: exact !important; print-color-adjust: exact !important; color-adjust: exact !important; }}
    body {{ background: #FFFFFF !important; padding: 6mm !important; }}
    .toolbar {{ display: none !important; }}
    .sheet {{ max-width: 100% !important; gap: 8mm !important; }}
    .sticker {{ box-shadow: none !important; }}
    @page {{ size: A4 landscape; margin: 6mm; }}
  }}
</style>
</head>
<body>
  <div class="toolbar">
    <div>
      <h1>🖨️ {_html.escape(sayfa_baslik)}</h1>
      <p>Araç ön/yan camına yapıştırmak ve PVC kaplamak için hazır kurumsal QR etiket çıktısı (A4 Yatay'da 2'li yerleşim).</p>
    </div>
    <div class="tb-actions">
      {cift_buton_html}
      <button class="tb-btn primary" onclick="window.print()">🖨️ Yazdır / PDF Kaydet</button>
    </div>
  </div>
  <main class="sheet" id="sheet">
    {"".join(kartlar_html)}
  </main>
  <script>
    function toggleYedek() {{
      const s = document.getElementById('sheet');
      const b = document.getElementById('btnToggle');
      s.classList.toggle('single');
      b.textContent = s.classList.contains('single') ? '📑 2 Adet (Ön Cam + Yedek)' : '📄 Sadece 1 Adet Göster';
    }}
  </script>
</body>
</html>"""

        out_path = Path(tempfile.gettempdir()) / f"balsuyu_qr_etiket_{len(servis_listesi)}.html"
        out_path.write_text(html_doc, encoding="utf-8")
        webbrowser.open(out_path.as_uri())

    def servis_duzenle_modal(self, srv):
        win = ctk.CTkToplevel(self)
        win.title(f"Servis Düzenle — {srv.get('plaka')}")
        win.geometry("440x340")
        win.attributes("-topmost", True)
        win.configure(fg_color="#FFFFFF")

        ctk.CTkLabel(
            win, text="✏️ Servis Bilgilerini Güncelle", font=ctk.CTkFont(size=15, weight="bold"), text_color="#0284C7"
        ).pack(pady=(12, 8))

        g = ctk.CTkFrame(win, fg_color="transparent")
        g.pack(padx=20, pady=4, fill="both", expand=True)

        kutular = {}
        for idx, (etiket, key) in enumerate([
            ("Plaka:", "plaka"),
            ("Hat Adı:", "hatAdi"),
            ("Güzergah:", "guzergah"),
            ("Şoför Adı:", "soforAdi"),
            ("Şoför Tel:", "soforTel"),
        ]):
            ctk.CTkLabel(g, text=etiket, font=ctk.CTkFont(size=11, weight="bold")).grid(row=idx, column=0, sticky="e", padx=8, pady=5)
            e = ctk.CTkEntry(g, width=250, fg_color="#F1F5F9", border_color="#94A3B8")
            e.insert(0, str(srv.get(key, "") or ""))
            e.grid(row=idx, column=1, sticky="w", padx=8, pady=5)
            kutular[key] = e

        def kaydet():
            paket = {"token": self.token, "islem": "SERVIS_GUNCELLE", "eskiPlaka": srv.get("plaka", "")}
            for k, ent in kutular.items():
                paket[k] = ent.get().strip()
            win.destroy()
            self._genel_post_gonder(paket, f"{paket['plaka']} güncellendi")

        ctk.CTkButton(win, text="💾 Kaydet", fg_color="#0284C7", width=240, height=36, command=kaydet).pack(pady=(6, 14))

    def servis_sil_onay(self, srv):
        if not messagebox.askyesno("Servis Sil", f"{srv.get('plaka')} servisini silmek istiyor musunuz?"):
            return
        self._genel_post_gonder(
            {"token": self.token, "islem": "SERVIS_SIL", "plaka": srv.get("plaka", "")},
            f"{srv.get('plaka')} silindi",
        )

    def _nobetci_yonetim_listesini_doldur(self):
        if not hasattr(self, "nobetci_yonetim_liste") or not self.nobetci_yonetim_liste.winfo_exists():
            return
        for w in self.nobetci_yonetim_liste.winfo_children():
            w.destroy()
        for nb in self.nobetciler:
            kart = ctk.CTkFrame(
                self.nobetci_yonetim_liste, fg_color="#FFFFFF", border_color="#CBD5E1", border_width=1, corner_radius=8
            )
            kart.pack(fill="x", pady=3, padx=4)
            ctk.CTkLabel(
                kart,
                text=f"{nb.get('gun', '')} — {nb.get('ogretmen', '')}",
                font=ctk.CTkFont(size=12, weight="bold"),
                text_color="#0F172A",
            ).pack(side="left", padx=10, pady=7)
            ctk.CTkLabel(
                kart,
                text=f"Md.Yrd: {nb.get('mudurYrd', '-')}  |  PIN: {nb.get('pin', '****')}",
                font=ctk.CTkFont(size=11),
                text_color="#475569",
            ).pack(side="left", padx=8)

            ctk.CTkButton(
                kart,
                text="🗑️",
                fg_color="#FEE2E2",
                hover_color="#FECACA",
                text_color="#B91C1C",
                width=32,
                height=24,
                command=lambda n=nb: self.nobetci_sil_onay(n),
            ).pack(side="right", padx=(2, 8))
            ctk.CTkButton(
                kart,
                text="✏️ Düzenle",
                fg_color="#E0F2FE",
                hover_color="#BAE6FD",
                text_color="#0369A1",
                width=74,
                height=24,
                command=lambda n=nb: self.nobetci_modal_ac(n),
            ).pack(side="right", padx=2)

    def nobetci_modal_ac(self, nb):
        win = ctk.CTkToplevel(self)
        win.title("Nöbetçi Düzenle" if nb else "Yeni Nöbetçi Ekle")
        win.geometry("430x300")
        win.attributes("-topmost", True)
        win.configure(fg_color="#FFFFFF")

        ctk.CTkLabel(
            win,
            text="✏️ Nöbetçi Güncelle" if nb else "➕ Yeni Nöbetçi / İdareci Ekle",
            font=ctk.CTkFont(size=14, weight="bold"),
            text_color="#0F766E",
        ).pack(pady=(12, 8))

        g = ctk.CTkFrame(win, fg_color="transparent")
        g.pack(padx=20, pady=4, fill="both", expand=True)

        kutular = {}
        for idx, (etiket, key, ph) in enumerate([
            ("Gün (veya Her Gün):", "gun", "Pazartesi / Her Gün"),
            ("Öğretmen / İdareci:", "ogretmen", "Ad Soyad"),
            ("Nöbetçi Md. Yrd.:", "mudurYrd", "Ad Soyad"),
            ("Giriş PIN (4 Hane):", "pin", "Örn: 1234"),
        ]):
            ctk.CTkLabel(g, text=etiket, font=ctk.CTkFont(size=11, weight="bold")).grid(row=idx, column=0, sticky="e", padx=8, pady=5)
            e = ctk.CTkEntry(g, width=220, fg_color="#F1F5F9", border_color="#94A3B8", placeholder_text=ph)
            if nb:
                e.insert(0, str(nb.get(key, "") or ""))
            e.grid(row=idx, column=1, sticky="w", padx=8, pady=5)
            kutular[key] = e

        def kaydet():
            paket = {
                "token": self.token,
                "islem": "NOBETCI_GUNCELLE" if nb else "NOBETCI_EKLE",
                "gun": kutular["gun"].get().strip(),
                "ogretmen": kutular["ogretmen"].get().strip(),
                "mudurYrd": kutular["mudurYrd"].get().strip(),
                "pin": kutular["pin"].get().strip(),
            }
            if nb:
                paket["eskiOgretmen"] = nb.get("ogretmen", "")
                paket["eskiGun"] = nb.get("gun", "")
            win.destroy()
            self._genel_post_gonder(paket, f"{paket['ogretmen']} kaydedildi")

        ctk.CTkButton(win, text="💾 Kaydet", fg_color="#0F766E", width=220, height=34, command=kaydet).pack(pady=(4, 12))

    def nobetci_sil_onay(self, nb):
        if not messagebox.askyesno("Nöbetçi Sil", f"{nb.get('ogretmen')} ({nb.get('gun')}) kaydını silmek istiyor musunuz?"):
            return
        self._genel_post_gonder(
            {"token": self.token, "islem": "NOBETCI_SIL", "ogretmen": nb.get("ogretmen", ""), "gun": nb.get("gun", "")},
            f"{nb.get('ogretmen')} silindi",
        )

    def _genel_post_gonder(self, paket, basari_etiket):
        if not self.token:
            return
        self._islem_yapiliyor = True
        if hasattr(self, "lbl_islem_bilgi") and self.lbl_islem_bilgi.winfo_exists():
            self.lbl_islem_bilgi.configure(text="⏳ İşlem buluta gönderiliyor...", text_color="#0369A1")

        def _gonder():
            res = api_post(paket)
            self.after(0, lambda: self._yonetici_islem_sonucu(res, basari_etiket))

        threading.Thread(target=_gonder, daemon=True).start()

    # -----------------------------------------------------------------------
    # CANLI ÖĞRENCİ / SERVİS HAREKET İŞLEMLERİ
    # -----------------------------------------------------------------------
    def yonetici_ogrenci_islem(self, ogr, islem_kodu, ek_veri=None):
        if not self.token or self._islem_yapiliyor:
            return
        self._islem_yapiliyor = True
        ad = ogr.get("adSoyad", "")
        self.lbl_islem_bilgi.configure(text=f"⏳ {ad} güncelleniyor...", text_color="#0369A1")
        self.listeyi_doldur(zorla=True)

        paket = {
            "token": self.token,
            "okulNo": ogr.get("okulNo", ""),
            "plaka": ogr.get("plaka", self.secili_plaka or ""),
            "koy": ogr.get("koyDurak", ""),
            "adSoyad": ad,
            "sinif": ogr.get("sinif", ""),
            "islem": islem_kodu,
            "yontem": "Yönetim Paneli (Masaüstü)",
            "ogretmen": self.aktif_kullanici or "İdare",
        }
        if isinstance(ek_veri, dict):
            paket.update(ek_veri)

        def _gonder():
            res = api_post(paket)
            self.after(0, lambda: self._yonetici_islem_sonucu(res, f"{ad} ({islem_kodu})"))

        threading.Thread(target=_gonder, daemon=True).start()

    def yonetici_sabah_tamam_onayla(self):
        if not self.token or not self.secili_plaka or self._islem_yapiliyor:
            return
        norm_p = normalize_plaka(self.secili_plaka)
        secili_servis = next(
            (s for s in self.servisler if normalize_plaka(s.get("plaka", "")) == norm_p),
            None,
        )
        if not secili_servis:
            return

        self._islem_yapiliyor = True
        plaka = secili_servis.get("plaka", self.secili_plaka)
        self.lbl_islem_bilgi.configure(text=f"⏳ {plaka} sabah indirme tamamlanıyor...", text_color="#0369A1")
        self.listeyi_doldur(zorla=True)

        paket = {
            "token": self.token,
            "plaka": plaka,
            "koy": secili_servis.get("guzergah", "-"),
            "adSoyad": f"Şoför: {secili_servis.get('soforAdi', '-')}",
            "sinif": "-",
            "islem": "SERVIS_SABAH_TAMAM",
            "yontem": "Yönetim Paneli (Masaüstü)",
            "ogretmen": self.aktif_kullanici or "İdare",
        }

        def _gonder():
            res = api_post(paket)
            self.after(0, lambda: self._yonetici_islem_sonucu(res, f"{plaka} Sabah İndirme Tamamlandı"))

        threading.Thread(target=_gonder, daemon=True).start()

    def _yonetici_islem_sonucu(self, res, etiket):
        self._islem_yapiliyor = False
        if not self.aktif_kullanici:
            return

        if res.get("yetkisiz") is True:
            self.oturum_doldu()
            return

        if res.get("basarili") is True:
            self.bell()
            if hasattr(self, "lbl_islem_bilgi") and self.lbl_islem_bilgi.winfo_exists():
                self.lbl_islem_bilgi.configure(text=f"✅ {etiket}!", text_color="#166534")
            self._son_render_imzasi = None
            self.verileri_cek_arkaplan()
        else:
            hata = res.get("hata") or "İşlem kaydedilemedi."
            if hasattr(self, "lbl_islem_bilgi") and self.lbl_islem_bilgi.winfo_exists():
                self.lbl_islem_bilgi.configure(text=f"❌ {hata}", text_color="#DC2626")
            self.listeyi_doldur(zorla=True)

    def ogrenci_kaydet_bulut(self):
        if not self.token:
            return

        paket = {
            "token": self.token,
            "islem": "OGRENCI_EKLE",
            "okulNo": self.ent_no.get().strip(),
            "adSoyad": self.ent_ad.get().strip(),
            "sinif": self.ent_sinif.get().strip(),
            "koyDurak": self.ent_durak.get().strip(),
            "plaka": self.ent_plaka.get().strip(),
            "veliTel": self.ent_veli_tel.get().strip(),
            "ogrenciTel": self.ent_ogr_tel.get().strip(),
            "sifre": self.ent_sifre.get().strip(),
        }

        if not paket["okulNo"] or not paket["adSoyad"]:
            self.lbl_ogr_durum.configure(text="⚠️ Okul No ve Ad Soyad alanları zorunludur.", text_color="#DC2626")
            return

        self.btn_kaydet_ogr.configure(state="disabled", text="Kaydediliyor...")
        self.lbl_ogr_durum.configure(text="Buluta gönderiliyor...", text_color="#0369A1")

        def _gonder():
            res = api_post(paket)
            self.after(0, lambda: self._ogrenci_kayit_sonucu(res, paket["adSoyad"]))

        threading.Thread(target=_gonder, daemon=True).start()

    def _ogrenci_kayit_sonucu(self, res, ad_soyad):
        if not hasattr(self, "btn_kaydet_ogr") or not self.btn_kaydet_ogr.winfo_exists():
            return

        self.btn_kaydet_ogr.configure(
            state="normal", text="💾 Öğrenciyi Buluta Kaydet (Telefonlara Gönder)"
        )

        if res.get("yetkisiz") is True:
            self.oturum_doldu()
            return

        if res.get("basarili") is True:
            self.bell()
            for ent in (
                self.ent_no,
                self.ent_ad,
                self.ent_sinif,
                self.ent_durak,
                self.ent_plaka,
                self.ent_veli_tel,
                self.ent_ogr_tel,
                self.ent_sifre,
            ):
                ent.delete(0, "end")
            self.lbl_ogr_durum.configure(
                text=f"✅ {ad_soyad} başarıyla Google E-Tablolar'a kaydedildi!",
                text_color="#166534",
            )
            self._son_render_imzasi = None
            self.verileri_cek_arkaplan()
        else:
            hata = res.get("hata") or "Öğrenci kaydedilemedi."
            self.lbl_ogr_durum.configure(text=f"❌ Hata: {hata}", text_color="#DC2626")

    def servis_kaydet_bulut(self):
        if not self.token:
            return

        paket = {
            "token": self.token,
            "islem": "SERVIS_EKLE",
            "plaka": self.ent_s_plaka.get().strip(),
            "hatAdi": self.ent_s_hat.get().strip(),
            "guzergah": self.ent_s_guzergah.get().strip(),
            "soforAdi": self.ent_s_sofor.get().strip(),
            "soforTel": self.ent_s_tel.get().strip(),
        }

        if not paket["plaka"]:
            self.lbl_servis_durum.configure(text="⚠️ Plaka alanı zorunludur.", text_color="#DC2626")
            return

        self.btn_kaydet_servis.configure(state="disabled", text="Kaydediliyor...")
        self.lbl_servis_durum.configure(text="Buluta gönderiliyor...", text_color="#0369A1")

        def _gonder():
            res = api_post(paket)
            self.after(0, lambda: self._servis_kayit_sonucu(res, paket["plaka"]))

        threading.Thread(target=_gonder, daemon=True).start()

    def _servis_kayit_sonucu(self, res, plaka):
        if not hasattr(self, "btn_kaydet_servis") or not self.btn_kaydet_servis.winfo_exists():
            return

        self.btn_kaydet_servis.configure(state="normal", text="🚌 Servisi Kaydet")

        if res.get("yetkisiz") is True:
            self.oturum_doldu()
            return

        if res.get("basarili") is True:
            self.bell()
            for ent in (
                self.ent_s_plaka,
                self.ent_s_hat,
                self.ent_s_guzergah,
                self.ent_s_sofor,
                self.ent_s_tel,
            ):
                ent.delete(0, "end")
            self.lbl_servis_durum.configure(
                text=f"✅ {plaka} servisi başarıyla Google E-Tablolar'a kaydedildi!",
                text_color="#166534",
            )
            self._son_render_imzasi = None
            self.verileri_cek_arkaplan()
        else:
            hata = res.get("hata") or "Servis kaydedilemedi."
            self.lbl_servis_durum.configure(text=f"❌ Hata: {hata}", text_color="#DC2626")

    def otomatik_canli_kontrol(self):
        if self.aktif_kullanici and self.token:
            self._saat_durumunu_guncelle()
            self.verileri_cek_arkaplan()
            self._oto_timer_id = self.after(6000, self.otomatik_canli_kontrol)
        else:
            self._oto_timer_id = None


if __name__ == "__main__":
    app = BalsuyuYonetimApp()
    app.mainloop()
