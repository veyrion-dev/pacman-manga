import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/store.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/translation.dart';

/// Shared translation UI (v2.2.0): engine factory, manga bubble
/// overlay, correction dialog and the translation settings body.

final MlKitTranslator sharedMlKitTranslator = MlKitTranslator();
final MangaOcr sharedMangaOcr = MangaOcr();
final AiKeyStore sharedAiKeyStore = AiKeyStore();

/// Build the orchestrator from current settings. The API is wired
/// only when enabled, consented, modelled and keyed.
Future<TranslationEngine> buildTranslationEngine(
  AppController controller,
) async {
  final settings = controller.settings;
  RawTranslator? api;
  if (settings.aiApiEnabled &&
      settings.aiApiConsented &&
      settings.aiApiModel.trim().isNotEmpty) {
    final key = await sharedAiKeyStore.read();
    if (key != null && key.isNotEmpty) {
      api = AiApiTranslator(
        endpoint: settings.aiApiEndpoint,
        model: settings.aiApiModel.trim(),
        apiKey: key,
      );
    }
  }
  return TranslationEngine(
    memory: controller.translationMemory,
    local: sharedMlKitTranslator,
    api: api,
    apiConsented: settings.aiApiConsented,
    onLearned: controller.translationMemoryChanged,
  );
}

/// Arabic bubble overlay over a manga page. [bubbles] carry
/// normalised rects; the page is assumed contain-fitted in the box.
class BubbleOverlay extends StatelessWidget {
  const BubbleOverlay({
    super.key,
    required this.bubbles,
    required this.imageSize,
    required this.fontSize,
    this.onTapBubble,
  });

  final List<OcrBubble> bubbles;
  final Size imageSize;
  final double fontSize;
  final void Function(OcrBubble bubble)? onTapBubble;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final box = Size(constraints.maxWidth, constraints.maxHeight);
        final scale =
            (box.width / imageSize.width) < (box.height / imageSize.height)
            ? box.width / imageSize.width
            : box.height / imageSize.height;
        final shown = Size(imageSize.width * scale, imageSize.height * scale);
        final offset = Offset(
          (box.width - shown.width) / 2,
          (box.height - shown.height) / 2,
        );
        return Stack(
          children: [
            for (final bubble in bubbles)
              if (bubble.translation.isNotEmpty)
                Positioned(
                  left: offset.dx + bubble.rect.left * shown.width - 4,
                  top: offset.dy + bubble.rect.top * shown.height - 4,
                  width: bubble.rect.width * shown.width + 8,
                  child: GestureDetector(
                    onTap: onTapBubble == null
                        ? null
                        : () => onTapBubble!(bubble),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.black26),
                      ),
                      child: Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(
                          bubble.translation,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.black,
                            fontSize: fontSize,
                            height: 1.35,
                            fontFamily: 'NotoNaskhArabic',
                            fontFamilyFallback: const ['NotoKufiArabic'],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
          ],
        );
      },
    );
  }
}

/// Edit a translation; the correction overrides machine output and is
/// learned into the memory file for this work.
Future<void> showCorrectionDialog(
  BuildContext context, {
  required String source,
  required String current,
  required String workId,
}) async {
  final scope = AppScope.of(context);
  final s = scope.strings(context);
  final controller = TextEditingController(text: current);
  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(s.t('تصحيح الترجمة', 'Correct translation')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(source, style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 12),
          Directionality(
            textDirection: TextDirection.rtl,
            child: TextField(
              controller: controller,
              maxLines: 4,
              autofocus: true,
              decoration: InputDecoration(
                labelText: s.t('الترجمة العربية', 'Arabic translation'),
                border: const OutlineInputBorder(),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(s.t('إلغاء', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(s.t('حفظ', 'Save')),
        ),
      ],
    ),
  );
  if (saved == true && controller.text.trim().isNotEmpty) {
    scope.controller.translationMemory.correct(
      source,
      controller.text.trim(),
      workId: workId,
    );
    scope.controller.translationMemoryChanged();
  }
  controller.dispose();
}

/// Translation settings body: mode, font size, model download, AI
/// API link and the translation-memory file.
class TranslationSettingsBody extends StatefulWidget {
  const TranslationSettingsBody({super.key});

  @override
  State<TranslationSettingsBody> createState() =>
      _TranslationSettingsBodyState();
}

class _TranslationSettingsBodyState extends State<TranslationSettingsBody> {
  bool? _modelsReady;
  bool _downloading = false;
  bool _hasKey = false;
  final _endpoint = TextEditingController();
  final _model = TextEditingController();
  final _key = TextEditingController();
  bool _seeded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_seeded) return;
    _seeded = true;
    final settings = AppScope.of(context).controller.settings;
    _endpoint.text = settings.aiApiEndpoint;
    _model.text = settings.aiApiModel;
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final ready = await sharedMlKitTranslator.modelsDownloaded();
      final key = await sharedAiKeyStore.read();
      if (mounted) {
        setState(() {
          _modelsReady = ready;
          _hasKey = key != null && key.isNotEmpty;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _modelsReady = false);
    }
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    final settings = controller.settings;
    final memory = controller.translationMemory;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SoftCard(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Column(
              children: [
                ListTile(
                  title: Text(s.t('وضع الترجمة', 'Translation mode')),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        for (final (value, label) in [
                          ('off', s.t('إيقاف', 'Off')),
                          ('ondemand', s.t('عند الطلب', 'On demand')),
                          ('auto', s.t('تلقائي', 'Auto')),
                        ])
                          ChoiceChip(
                            label: Text(label),
                            selected: settings.translationMode == value,
                            onSelected: (_) => controller.updateSettings(
                              (st) => st.translationMode = value,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                ListTile(
                  title: Text(s.t('حجم خط الترجمة', 'Translation font size')),
                  subtitle: Slider(
                    value: settings.translationFontSize.clamp(11, 24),
                    min: 11,
                    max: 24,
                    divisions: 13,
                    label: settings.translationFontSize.round().toString(),
                    onChanged: (v) => controller.updateSettings(
                      (st) => st.translationFontSize = v,
                    ),
                  ),
                ),
                ListTile(
                  leading: const PacIcon(PacIconName.download, size: 20),
                  title: Text(
                    s.t(
                      'نموذج الترجمة على الجهاز',
                      'On-device translation model',
                    ),
                  ),
                  subtitle: Text(
                    _modelsReady == true
                        ? s.t(
                            'منزّل، يعمل بدون نت',
                            'Downloaded, works offline',
                          )
                        : s.t(
                            'ينزّل مرة واحدة حوالي 30 ميجا ثم يعمل بدون نت',
                            'Downloads once (~30 MB), then works offline',
                          ),
                  ),
                  trailing: _downloading
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : FilledButton(
                          onPressed: _modelsReady == true
                              ? null
                              : () async {
                                  setState(() => _downloading = true);
                                  try {
                                    await sharedMlKitTranslator
                                        .downloadModels();
                                  } catch (e) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(content: Text('$e')),
                                          );
                                    }
                                  }
                                  if (mounted) {
                                    setState(() => _downloading = false);
                                  }
                                  await _refresh();
                                },
                          child: Text(s.t('تنزيل', 'Download')),
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SoftCard(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Column(
              children: [
                SwitchListTile(
                  title: Text(s.t('ربط API ذكاء اصطناعي', 'Link an AI API')),
                  subtitle: Text(
                    s.t(
                      'للنصوص الصعبة والجديدة فقط، بمفتاحك داخل التطبيق',
                      'Hard/new text only, with your own in-app key',
                    ),
                  ),
                  value: settings.aiApiEnabled,
                  onChanged: (v) =>
                      controller.updateSettings((st) => st.aiApiEnabled = v),
                ),
                if (settings.aiApiEnabled) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: TextField(
                      controller: _endpoint,
                      decoration: const InputDecoration(
                        labelText: 'Endpoint (OpenAI-compatible)',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) => controller.updateSettings(
                        (st) => st.aiApiEndpoint = v.trim(),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: TextField(
                      controller: _model,
                      decoration: InputDecoration(
                        labelText: s.t('النموذج', 'Model'),
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (v) => controller.updateSettings(
                        (st) => st.aiApiModel = v.trim(),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: TextField(
                      controller: _key,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: _hasKey
                            ? s.t(
                                'مفتاح API محفوظ بأمان',
                                'API key saved securely',
                              )
                            : s.t('مفتاح API', 'API key'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Row(
                      children: [
                        FilledButton(
                          onPressed: () async {
                            if (_key.text.trim().isEmpty) return;
                            await sharedAiKeyStore.write(_key.text);
                            _key.clear();
                            await _refresh();
                          },
                          child: Text(s.t('حفظ المفتاح', 'Save key')),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: _hasKey
                              ? () async {
                                  await sharedAiKeyStore.delete();
                                  await _refresh();
                                }
                              : null,
                          child: Text(s.t('حذف المفتاح', 'Delete key')),
                        ),
                      ],
                    ),
                  ),
                  SwitchListTile(
                    title: Text(
                      s.t(
                        'أوافق على إرسال النص الصعب إلى API',
                        'I consent to sending hard text to the API',
                      ),
                    ),
                    value: settings.aiApiConsented,
                    onChanged: (v) => controller.updateSettings(
                      (st) => st.aiApiConsented = v,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          SoftCard(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Column(
              children: [
                ListTile(
                  leading: const PacIcon(PacIconName.database, size: 20),
                  title: Text(s.t('ملف الترجمة', 'Translation memory file')),
                  subtitle: Text(
                    s.t(
                      '${memory.length} مدخل • ${memory.names} اسم • '
                          '${memory.corrections} تصحيح',
                      '${memory.length} entries • ${memory.names} names • '
                          '${memory.corrections} corrections',
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        icon: const PacIcon(PacIconName.external, size: 16),
                        label: Text(s.t('تصدير ومشاركة', 'Export & share')),
                        onPressed: () => _exportMemory(context, s),
                      ),
                      OutlinedButton.icon(
                        icon: const PacIcon(PacIconName.download, size: 16),
                        label: Text(s.t('استيراد', 'Import')),
                        onPressed: () => _importMemory(context, s),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _exportMemory(BuildContext context, S s) async {
    final controller = AppScope.of(context).controller;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/noun-manga-translation-memory.json');
    await file.writeAsString(controller.translationMemory.exportText());
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        subject: s.t('ملف ترجمة noun Manga', 'noun Manga translation memory'),
      ),
    );
  }

  Future<void> _importMemory(BuildContext context, S s) async {
    final controller = AppScope.of(context).controller;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null) return;
    try {
      final text = await File(path).readAsString(encoding: utf8);
      final changed = controller.translationMemory.importText(text);
      controller.translationMemoryChanged();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.t(
                'استُورد ملف الترجمة: $changed مدخل',
                'Translation memory imported: $changed entries',
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }
}
