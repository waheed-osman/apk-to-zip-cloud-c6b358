/// القوالب التي يرفعها التطبيق تلقائياً إلى مستودع GitHub الخاص (مرة واحدة).
class WorkflowTemplates {
  WorkflowTemplates._();

  static const String unpackWorkflowPath = '.github/workflows/unpack.yml';
  static const String packScriptPath = 'scripts/pack_blueprint.py';

  static const String unpackWorkflowYml = r'''name: Unpack APK Blueprint

on:
  workflow_dispatch:
    inputs:
      tag:
        description: Release tag containing the uploaded APK
        required: true
      asset_name:
        description: Uploaded APK filename
        required: true
      app_name:
        description: Display label hint
        required: false
        default: app

permissions:
  contents: write

jobs:
  unpack:
    runs-on: ubuntu-latest
    timeout-minutes: 15
    env:
      GH_TOKEN: ${{ github.token }}

    steps:
      - name: Checkout repository
        uses: actions/checkout@v4

      - name: Install Java, Python & apktool
        run: |
          sudo apt-get update -qq
          sudo apt-get install -y -qq default-jre-headless python3 unzip curl
          curl -sSL -o /tmp/apktool.jar https://github.com/iBotPeaches/Apktool/releases/download/v2.9.3/apktool_2.9.3.jar
          echo -e '#!/bin/sh\nexec java -jar /tmp/apktool.jar "$@"' | sudo tee /usr/local/bin/apktool >/dev/null
          sudo chmod +x /usr/local/bin/apktool
          apktool --version

      - name: Download jadx (fast class inventory)
        run: |
          curl -sSL -o /tmp/jadx.zip https://github.com/skylot/jadx/releases/download/v1.5.0/jadx-1.5.0.zip
          sudo mkdir -p /opt/jadx
          sudo unzip -q -o /tmp/jadx.zip -d /opt/jadx
          sudo ln -sf /opt/jadx/bin/jadx /usr/local/bin/jadx
          jadx --version || true

      - name: Download APK from release
        env:
          TAG: ${{ inputs.tag }}
          ASSET: ${{ inputs.asset_name }}
        run: |
          mkdir -p work
          gh release download "$TAG" --pattern "$ASSET" --dir work --repo "${{ github.repository }}"
          mv "work/$ASSET" work/input.apk
          ls -lh work/input.apk

      - name: Decode resources & manifest with apktool
        run: |
          apktool d -f -s -o work/decoded work/input.apk || apktool d -f -r -s -o work/decoded work/input.apk

      - name: Extract class names with jadx (best effort)
        run: |
          timeout 240 jadx --no-res --deobf -d work/jadx_out work/input.apk >/dev/null 2>&1 || true
          mkdir -p work/meta
          if [ -d work/jadx_out/sources ]; then
            find work/jadx_out/sources -type f -name '*.java' | sed 's|work/jadx_out/sources/||' | sort > work/meta/jadx_classes.txt
          else
            touch work/meta/jadx_classes.txt
          fi
          wc -l work/meta/jadx_classes.txt

      - name: Pack organized blueprint.zip
        env:
          APP_NAME: ${{ inputs.app_name }}
        run: |
          python3 scripts/pack_blueprint.py work/decoded work/meta work/blueprint.zip "$APP_NAME"
          ls -lh work/blueprint.zip

      - name: Upload blueprint.zip to release (bypasses Actions artifact quota)
        env:
          TAG: ${{ inputs.tag }}
          ASSET: ${{ inputs.asset_name }}
        run: |
          gh release upload "$TAG" work/blueprint.zip --clobber --repo "${{ github.repository }}"
          gh release delete-asset "$TAG" "$ASSET" --yes --repo "${{ github.repository }}" || true

      - name: Cleanup failed release
        if: failure()
        env:
          TAG: ${{ inputs.tag }}
        run: |
          gh release delete "$TAG" --yes --cleanup-tag --repo "${{ github.repository }}" || true
''';

  static const String packBlueprintPy = r'''import json
import os
import re
import sys
import zipfile
import xml.etree.ElementTree as ET

# تصفية أنشطة الإعلانات والفوترة والنظام حتى لا تلوّث PROMPT.txt أو REPORT.md
NOISE_ACTIVITY_RE = re.compile(
    r'(?:ProxyBilling|AdActivity|AudienceNetwork|OutOfContextTesting|SignInHub|'
    r'GoogleApiActivity|HiddenActivity|IdentityCredential|Trampoline|HsdpShim|'
    r'NotificationHandler|CaptureActivity|WebViewActivity|AppLovin|UnityAds|'
    r'FacebookActivity|CustomTab|LicenseActivity|PlayCore)',
    re.IGNORECASE,
)

def read_text(path):
    try:
        with open(path, 'r', encoding='utf-8', errors='replace') as f:
            return f.read()
    except Exception:
        return ''

def safe_pkg_slug(raw):
    slug = re.sub(r'[^a-z0-9_]+', '_', (raw or 'app').lower()).strip('_')
    slug = re.sub(r'_+', '_', slug)
    if not slug or slug[0].isdigit() or slug in ('base', 'app', 'flutter', 'dart'):
        slug = 'extracted_app'
    return slug[:30]

def escape_dart_str(s):
    return (s or '').replace('\\', '\\\\').replace("'", "\\'").replace('\n', ' ').replace('\r', ' ')

def build_starter_pubspec(pkg_slug, display_name):
    return f"""name: {pkg_slug}
description: مشروع ابتدائي مستخرج من {display_name} وجاهز للتطوير في مصنع التطبيقات.
publish_to: "none"
version: 1.0.0+1

environment:
  sdk: ">=3.8.0 <4.0.0"

dependencies:
  flutter:
    sdk: flutter

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^5.0.0

flutter:
  uses-material-design: true
"""

def build_starter_main_dart(display_name, pkg, activities, colors, assets_sample):
    title = escape_dart_str(display_name)
    pkg_s = escape_dart_str(pkg)
    acts_dart = ',\n'.join(f"    '{escape_dart_str(a)}'" for a in activities[:15])
    cols_dart = ',\n'.join(f"    '{escape_dart_str(c)}'" for c in colors[:10])
    assets_dart = ',\n'.join(f"    '{escape_dart_str(a)}'" for a in assets_sample[:15])
    return f"""import 'package:flutter/material.dart';

void main() {{
  runApp(const BlueprintStarterApp());
}}

class BlueprintStarterApp extends StatelessWidget {{
  const BlueprintStarterApp({{super.key}});

  @override
  Widget build(BuildContext context) {{
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF1D873B),
      brightness: Brightness.light,
    );
    return MaterialApp(
      title: '{title}',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: const Color(0xFFF6F8F6),
        cardTheme: CardThemeData(
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.55)),
          ),
        ),
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: BlueprintHomePage(),
      ),
    );
  }}
}}

class BlueprintHomePage extends StatelessWidget {{
  const BlueprintHomePage({{super.key}});

  static const List<String> _activities = [
{acts_dart}
  ];

  static const List<String> _colors = [
{cols_dart}
  ];

  static const List<String> _assets = [
{assets_dart}
  ];

  @override
  Widget build(BuildContext context) {{
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('{title}'),
        centerTitle: true,
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'مشروع ابتدائي جاهز للتطوير في المصنع',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  const Text('الحزمة المرجعية: {pkg_s}'),
                  const SizedBox(height: 6),
                  Text(
                    'استخدم زر «تعديل المشروع» داخل المصنع لبناء الشاشات الفعلية شاشةً شاشةً اعتماداً على البيانات المستخرجة في REPORT.md وPROMPT.txt.',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_activities.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('الشاشات الحقيقية المرصودة (${{_activities.length}})',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final a in _activities)
                          Chip(label: Text(a, style: const TextStyle(fontSize: 12))),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          if (_colors.isNotEmpty) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('الألوان المرجعية المستخرجة',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    for (final c in _colors)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text('• $c', style: const TextStyle(fontSize: 12)),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (_assets.isNotEmpty) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('أبرز ملفات الأصول والخطوط',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    for (final a in _assets)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text('• $a', style: const TextStyle(fontSize: 12)),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }}
}}
"""

def main():
    decoded_dir, meta_dir, out_zip, app_name = sys.argv[1:5]
    manifest_path = os.path.join(decoded_dir, 'AndroidManifest.xml')
    manifest_text = read_text(manifest_path)

    pkg = 'غير محدد'
    m = re.search(r'package="([^"]+)"', manifest_text)
    if m:
        pkg = m.group(1)

    all_activities = []
    real_activities = []
    for am in re.finditer(r'<activity[^>]*android:name="([^"]+)"', manifest_text):
        full = am.group(1)
        short = full.split('.')[-1]
        if short and short not in all_activities:
            all_activities.append(short)
            if not NOISE_ACTIVITY_RE.search(full):
                real_activities.append(short)

    permissions = []
    for pm in re.finditer(r'<uses-permission[^>]*android:name="([^"]+)"', manifest_text):
        perm = pm.group(1).split('.')[-1]
        if perm and perm not in permissions:
            permissions.append(perm)

    strings_ar = []
    colors = []
    for val_dir_name in ('values-ar', 'values'):
        vdir = os.path.join(decoded_dir, 'res', val_dir_name)
        if not os.path.isdir(vdir):
            continue
        sp = os.path.join(vdir, 'strings.xml')
        if os.path.isfile(sp):
            try:
                root = ET.fromstring(read_text(sp))
                for el in root.findall('string'):
                    txt = (el.text or '').strip()
                    if not txt or len(txt) > 60:
                        continue
                    if val_dir_name == 'values-ar' or re.search(r'[\u0600-\u06FF]', txt):
                        if txt not in strings_ar:
                            strings_ar.append(txt)
            except Exception:
                pass
        cp = os.path.join(vdir, 'colors.xml')
        if os.path.isfile(cp) and not colors:
            try:
                root = ET.fromstring(read_text(cp))
                for el in root.findall('color'):
                    name = el.attrib.get('name', '')
                    if any(k in name.lower() for k in ('abc_', 'gnt_', 'material_grey', 'ripple_', 'dismiss_icon', 'button_material', 'primary_text_disabled')):
                        continue
                    val = (el.text or '').strip()
                    if val.startswith('#') and len(colors) < 20:
                        colors.append(f'{name}: {val}')
            except Exception:
                pass

    classes_path = os.path.join(meta_dir, 'jadx_classes.txt')
    all_classes = [l.strip() for l in read_text(classes_path).splitlines() if l.strip()]
    interesting_classes = [
        c for c in all_classes
        if not c.startswith(('android/', 'androidx/', 'kotlin/', 'kotlinx/', 'com/google/', 'java/', 'javax/', 'okhttp3/', 'retrofit2/'))
    ]

    assets_list = []
    fonts_list = []
    assets_dir = os.path.join(decoded_dir, 'assets')
    if os.path.isdir(assets_dir):
        for root, _, files in os.walk(assets_dir):
            for fn in sorted(files):
                rel = os.path.relpath(os.path.join(root, fn), decoded_dir).replace('\\', '/')
                assets_list.append(rel)
                if fn.lower().endswith(('.ttf', '.otf')):
                    fonts_list.append(fn)

    pkg_slug = safe_pkg_slug(pkg.split('.')[-1] if pkg != 'غير محدد' else app_name)
    display_name = app_name if app_name and app_name.lower() != 'base' else pkg_slug
    summary_activities = real_activities if real_activities else all_activities[:10]

    report = [
        f'# تقرير تحليل APK: {display_name}',
        '',
        f'- **اسم الحزمة:** `{pkg}`',
        f'- **الشاشات الحقيقية (بعد التصفية):** {len(real_activities)} (من أصل {len(all_activities)} Activity)',
        f'- **عدد الأصول داخل `assets/`:** {len(assets_list)}',
        f'- **عدد الخطوط:** {len(fonts_list)}',
        f'- **عدد كلاسات التطبيق المكتشفة (jadx):** {len(interesting_classes)}',
        '',
    ]
    if summary_activities:
        report.append('## الشاشات الحقيقية المرصودة (بعد حذف شاشات الإعلانات والنظام)')
        report.extend(f'- `{a}`' for a in summary_activities[:30])
        report.append('')
    if colors:
        report.append('## الألوان المستخرجة (`colors.xml` بعد التصفية)')
        report.extend(f'- `{c}`' for c in colors[:20])
        report.append('')
    if fonts_list:
        report.append('## الخطوط المتاحة')
        report.extend(f'- `{fn}`' for fn in sorted(set(fonts_list))[:25])
        report.append('')
    if strings_ar:
        report.append('## أبرز النصوص العربية (`strings.xml`)')
        report.extend(f'- {s}' for s in strings_ar[:50])
        report.append('')
    if permissions:
        report.append('## الأذونات (`uses-permission`)')
        report.extend(f'- `{p}`' for p in permissions[:30])
        report.append('')

    prompt = [
        f'أريد بناء تطبيق Flutter عربي RTL حقيقي ومنظم مستوحى من "{display_name}" (الحزمة المرجعية: {pkg}).',
        '',
        'قواعد مهمة جداً للنسخة الأولى:',
        '- الحد الأقصى لشريط التنقل السفلي هو 3 إلى 4 تبويبات فقط (لا تزد عن 4 تبويبات).',
        '- كل شاشة وزر يجب أن يؤدي وظيفة حقيقية بمنطق فعلي وبيانات واضحة.',
        '- ممنوع استخدام نوافذ AlertDialog وصفية فارغة أو رسائل «قريباً» أو «جاري فتح».',
        '- ممنوع إنشاء placeholder_screen.dart مشترك أو عداد + / - وهمي.',
        '- تصميم Material 3 متناسق مع RTL كامل.',
        '',
    ]
    if colors:
        prompt.append('ألوان مقترحة من التطبيق الأصلي:')
        prompt.append(' | '.join(colors[:6]))
        prompt.append('')
    if summary_activities:
        prompt.append('الشاشات الحقيقية المرجعية (تمت تصفية شاشات الإعلانات والنظام تلقائياً):')
        prompt.extend(f'- {a}' for a in summary_activities[:15])
        prompt.append('')
    if fonts_list:
        prompt.append('الخطوط المتاحة في الأصول:')
        prompt.append(', '.join(sorted(set(fonts_list))[:10]))
        prompt.append('')
    if strings_ar:
        prompt.append('مصطلحات وعناوين عربية من التطبيق الأصلي:')
        prompt.append(' | '.join(strings_ar[:25]))
        prompt.append('')

    report_txt = '\n'.join(report) + '\n'
    prompt_txt = '\n'.join(prompt).strip() + '\n'

    starter_pubspec = build_starter_pubspec(pkg_slug, display_name)
    starter_analysis = "include: package:flutter_lints/flutter_lints.yaml\n\nlinter:\n  rules:\n    prefer_const_constructors: false\n"
    starter_main = build_starter_main_dart(display_name, pkg, summary_activities, colors, sorted(set(fonts_list)) + assets_list[:10])

    with zipfile.ZipFile(out_zip, 'w', zipfile.ZIP_DEFLATED) as zf:
        # 1) هيكل مشروع Flutter ابتدائي نظيف يقبله المصنع مباشرة في «مشروعاتي»
        zf.writestr('pubspec.yaml', starter_pubspec.encode('utf-8'))
        zf.writestr('analysis_options.yaml', starter_analysis.encode('utf-8'))
        zf.writestr('tool/app_label.txt', (display_name[:24].strip() + '\n').encode('utf-8'))
        zf.writestr('lib/main.dart', starter_main.encode('utf-8'))

        # 2) ملفات التحليل والبرومبت المنقّح
        zf.writestr('REPORT.md', report_txt.encode('utf-8'))
        zf.writestr('PROMPT.txt', prompt_txt.encode('utf-8'))
        if os.path.isfile(manifest_path):
            zf.write(manifest_path, 'AndroidManifest.xml')
        if interesting_classes:
            zf.writestr('jadx_classes.txt', '\n'.join(interesting_classes[:500]).encode('utf-8'))

        for val_dir_name in ('values-ar', 'values'):
            vdir = os.path.join(decoded_dir, 'res', val_dir_name)
            if not os.path.isdir(vdir):
                continue
            for fn in ('strings.xml', 'colors.xml'):
                fp = os.path.join(vdir, fn)
                if os.path.isfile(fp):
                    zf.write(fp, f'decoded_values/{val_dir_name}/{fn}')

        # 3) فهرس واحد للأصول والخطوط بدلاً من رفع مئات الملفات المنفصلة
        #    لتفادي حد الطلبات الثانوي في GitHub (403 secondary rate limit)
        if assets_list or fonts_list:
            index_lines = [
                f'# فهرس الأصول والخطوط ({len(assets_list)} ملف، {len(fonts_list)} خط)',
                '',
            ]
            if fonts_list:
                index_lines.append('## الخطوط:')
                index_lines.extend(sorted(set(fonts_list))[:50])
                index_lines.append('')
            if assets_list:
                index_lines.append('## عينة من الأصول (أول 250 مسار):')
                index_lines.extend(assets_list[:250])
                index_lines.append('')
            zf.writestr('ASSETS_INDEX.txt', '\n'.join(index_lines).encode('utf-8'))

if __name__ == '__main__':
    main()
''';
}
