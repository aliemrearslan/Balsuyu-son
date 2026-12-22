import os
from PIL import Image

OUT = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(OUT)


def create_icon():
    candidates = [
        os.path.join(OUT, "app_icon.png"),
        os.path.join(ROOT, "assets", "arslanoglu_logo.jpg"),
    ]
    src_path = next((p for p in candidates if os.path.exists(p)), None)
    if not src_path:
        raise FileNotFoundError("Arslanoğlu Group HD logo kaynağı bulunamadı.")

    img = Image.open(src_path).convert("RGBA")
    if img.size != (1024, 1024):
        img = img.resize((1024, 1024), Image.Resampling.LANCZOS)

    png_path = os.path.join(OUT, "app_icon.png")
    ico_path = os.path.join(OUT, "app_icon.ico")
    icns_path = os.path.join(OUT, "app_icon.icns")

    if os.path.abspath(src_path) != os.path.abspath(png_path):
        img.save(png_path, "PNG")
    img.save(
        ico_path,
        format="ICO",
        sizes=[(16, 16), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )
    try:
        img.save(icns_path, format="ICNS")
    except Exception:
        pass
    print("ARSLANOGLU_ICONS_READY:", png_path, ico_path, icns_path)


if __name__ == "__main__":
    create_icon()
