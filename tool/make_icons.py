"""Gera os ícones do app (logo "torre-estante") a partir de SVG.

Saída em android-res/ (copiada para o projeto Android pelo patch_android.py):
- mipmap-*/ic_launcher.png          ícone comum (Android < 8)
- mipmap-*/ic_launcher_foreground.png  camada da frente do ícone adaptável
- mipmap-anydpi-v26/ic_launcher.xml    ícone adaptável (fundo + frente + monocromático)
- drawable-*/ic_stat_rook.png        ícone branco da barra de notificação
"""
import pathlib

import cairosvg

root = pathlib.Path(__file__).resolve().parent.parent
out = root / "android-res"

# torre de madeira com estante (coordenadas num quadrado 120x120)
TOWER = """
<path d="M33 21 h11 v8 h7 v-8 h18 v8 h7 v-8 h11 v16 l-5 5 v39 l7 7 v9 h-58 v-9 l7 -7 v-39 l-5 -5 z" fill="#a8774a"/>
<path d="M38 42 h44 M38 88 h44" stroke="#8a5f38" stroke-width="2"/>
<rect x="42" y="47" width="36" height="36" rx="2" fill="#3a2a1c"/>
<rect x="42" y="64" width="36" height="3" fill="#a8774a"/>
<rect x="45" y="51" width="5" height="13" rx="1" fill="#f0d9b5"/><rect x="51" y="53" width="5" height="11" rx="1" fill="#3692e7"/>
<rect x="57" y="50" width="4" height="14" rx="1" fill="#f0d9b5"/><rect x="63" y="52" width="6" height="12" rx="1" fill="#c9a77a"/>
<rect x="70" y="54" width="5" height="10" rx="1" fill="#3692e7"/>
<rect x="45" y="70" width="6" height="13" rx="1" fill="#3692e7"/><rect x="52" y="72" width="5" height="11" rx="1" fill="#f0d9b5"/>
<rect x="58" y="69" width="5" height="14" rx="1" fill="#c9a77a"/><rect x="64" y="71" width="5" height="12" rx="1" fill="#f0d9b5"/>
<rect x="70" y="73" width="5" height="10" rx="1" fill="#3692e7"/>
"""
BG = "#262421"

def svg(body, size=120, bg=None, scale=1.0):
    off = (size - size * scale) / 2
    bgrect = f'<rect width="{size}" height="{size}" fill="{bg}"/>' if bg else ""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {size} {size}">{bgrect}'
            f'<g transform="translate({off} {off}) scale({scale})">{body}</g></svg>')

# silhueta branca: a torre com as prateleiras vazadas (ícone de notificação / monocromático)
SILHOUETTE = """
<path fill-rule="evenodd" fill="#ffffff" d="M33 21 h11 v8 h7 v-8 h18 v8 h7 v-8 h11 v16 l-5 5 v39 l7 7 v9 h-58 v-9 l7 -7 v-39 l-5 -5 z
 M42 47 h36 v17 h-36 z M42 67 h36 v16 h-36 z"/>
<g fill="#ffffff"><rect x="46" y="51" width="6" height="13"/><rect x="55" y="53" width="6" height="11"/><rect x="64" y="50" width="6" height="14"/>
<rect x="47" y="70" width="6" height="13"/><rect x="57" y="72" width="6" height="11"/><rect x="66" y="69" width="6" height="14"/></g>
"""
def png(svg_text, path, px):
    path.parent.mkdir(parents=True, exist_ok=True)
    cairosvg.svg2png(bytestring=svg_text.encode(), write_to=str(path), output_width=px, output_height=px)

(root / "assets" / "icon").mkdir(parents=True, exist_ok=True)
(root / "assets" / "icon" / "logo.svg").write_text(svg(TOWER, bg=BG))

dens = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
for d, k in dens.items():
    # comum: a torre um pouco maior sobre o fundo (o launcher arredonda)
    png(svg(TOWER, bg=BG, scale=1.12), out / f"mipmap-{d}" / "ic_launcher.png", int(48 * k))
    # adaptável: 108dp, com a torre dentro da área segura central (66dp)
    png(svg(TOWER, scale=0.95), out / f"mipmap-{d}" / "ic_launcher_foreground.png", int(108 * k))
    png(svg(SILHOUETTE, scale=0.95), out / f"mipmap-{d}" / "ic_launcher_monochrome.png", int(108 * k))
    png(svg(SILHOUETTE, scale=1.15), out / f"drawable-{d}" / "ic_stat_rook.png", int(24 * k))

(out / "mipmap-anydpi-v26").mkdir(parents=True, exist_ok=True)
(out / "mipmap-anydpi-v26" / "ic_launcher.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@color/ic_launcher_background"/>\n'
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
    '    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>\n'
    '</adaptive-icon>\n')
(out / "values").mkdir(parents=True, exist_ok=True)
(out / "values" / "ic_launcher_background.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
    f'    <color name="ic_launcher_background">{BG}</color>\n</resources>\n')

# prévia para conferir
png(svg(TOWER, bg=BG), root / "assets" / "icon" / "logo-512.png", 512)
print("Ícones gerados.")
