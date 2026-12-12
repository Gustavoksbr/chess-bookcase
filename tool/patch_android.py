"""Ajusta o projeto Android gerado pelo `flutter create`.

- assina o APK de release com a chave dos secrets do GitHub (para que as
  atualizações instalem por cima da versão anterior);
- define o nome do app exibido no celular.

Pode ser executado várias vezes sem efeito colateral.
"""
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent
gradle = root / "android" / "app" / "build.gradle.kts"
manifest = root / "android" / "app" / "src" / "main" / "AndroidManifest.xml"

if not gradle.exists():
    sys.exit(f"Arquivo não encontrado: {gradle}")

src = gradle.read_text()

if "keystoreProperties" not in src:
    header = (
        "import java.io.FileInputStream\n"
        "import java.util.Properties\n\n"
    )
    loader = (
        "\nval keystoreProperties = Properties()\n"
        "val keystorePropertiesFile = rootProject.file(\"key.properties\")\n"
        "if (keystorePropertiesFile.exists()) {\n"
        "    keystoreProperties.load(FileInputStream(keystorePropertiesFile))\n"
        "}\n\n"
    )
    signing = (
        "android {\n"
        "    signingConfigs {\n"
        "        create(\"release\") {\n"
        "            keyAlias = keystoreProperties[\"keyAlias\"] as String?\n"
        "            keyPassword = keystoreProperties[\"keyPassword\"] as String?\n"
        "            storeFile = keystoreProperties[\"storeFile\"]?.let { file(it) }\n"
        "            storePassword = keystoreProperties[\"storePassword\"] as String?\n"
        "        }\n"
        "    }\n"
    )
    src = header + src
    # carrega as propriedades logo antes do bloco android { ... }
    src = re.sub(r"\nandroid \{\n", "\n" + loader + signing, src, count=1)
    src, n = re.subn(
        r'signingConfig = signingConfigs\.getByName\("debug"\)',
        'signingConfig = if (keystorePropertiesFile.exists()) '
        'signingConfigs.getByName("release") else signingConfigs.getByName("debug")',
        src,
    )
    if n == 0:
        sys.exit("Não encontrei a linha de assinatura no build.gradle.kts")

src = src.replace("minSdk = flutter.minSdkVersion", "minSdk = maxOf(flutter.minSdkVersion, 24)")
# identificador do app na loja (o pacote Dart continua chess_bookcase)
src = re.sub(r'applicationId = "[^"]*"', 'applicationId = "com.rookcase"', src, count=1)
gradle.write_text(src)

m = manifest.read_text()
m = re.sub(r'android:label="[^"]*"', 'android:label="Rookcase"', m, count=1)
if "android.permission.INTERNET" not in m:
    # necessário para importar do Chess.com/Lichess e baixar a rede do Stockfish
    m = re.sub(r"(<manifest[^>]*>)", r'\1\n    <uses-permission android:name="android.permission.INTERNET"/>', m, count=1)
for perm in [
    "android.permission.FOREGROUND_SERVICE",
    "android.permission.FOREGROUND_SERVICE_DATA_SYNC",
    "android.permission.POST_NOTIFICATIONS",
    "android.permission.WAKE_LOCK",
]:
    # download em segundo plano, com notificação
    if perm not in m:
        m = re.sub(r"(<manifest[^>]*>)", r'\1\n    <uses-permission android:name="%s"/>' % perm, m, count=1)
if "flutter_foreground_task.service.ForegroundService" not in m:
    service = (
        '\n        <service\n'
        '            android:name="com.pravera.flutter_foreground_task.service.ForegroundService"\n'
        '            android:foregroundServiceType="dataSync"\n'
        '            android:exported="false" />\n'
        '        <meta-data\n'
        '            android:name="rookcase.NOTIFICATION_ICON"\n'
        '            android:resource="@drawable/ic_stat_rook" />\n'
    )
    m = m.replace("</application>", service + "    </application>", 1)
if 'android:host="oauth"' not in m:
    # volta do login do Lichess (com.rookcase://oauth/callback) para o app
    link = (
        '\n            <meta-data android:name="flutter_deeplinking_enabled" android:value="true" />\n'
        '            <intent-filter>\n'
        '                <action android:name="android.intent.action.VIEW" />\n'
        '                <category android:name="android.intent.category.DEFAULT" />\n'
        '                <category android:name="android.intent.category.BROWSABLE" />\n'
        '                <data android:scheme="com.rookcase" android:host="oauth" />\n'
        '            </intent-filter>'
    )
    m, n = re.subn(r'(<activity\b[^>]*android:name="\.MainActivity"[^>]*>)', lambda x: x.group(1) + link, m, count=1)
    if n == 0:
        sys.exit("Não encontrei a MainActivity no AndroidManifest.xml")
manifest.write_text(m)

# ícones (logo torre-estante), gerados por tool/make_icons.py
res_src = root / "android-res"
res_dst = root / "android" / "app" / "src" / "main" / "res"
if res_src.exists():
    import shutil
    for f in res_src.rglob("*"):
        if f.is_file():
            dst = res_dst / f.relative_to(res_src)
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(f, dst)

print("Projeto Android ajustado.")
