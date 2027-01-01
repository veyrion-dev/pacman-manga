import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/strings.dart';
import '../core/theme.dart';
import '../services/app_update.dart';

/// Settings update card: manual check -> available -> download with
/// progress (ApkDiffPatch delta when it matches exactly, verified
/// full-APK fallback) -> ready -> system installer. Every state is
/// explicit; failure shows its reason with a retry, and nothing
/// installs silently.
enum _Phase { idle, checking, upToDate, available, downloading, ready, failed }

class UpdateCard extends StatefulWidget {
  const UpdateCard({super.key, required this.s, this.actions});

  final S s;

  /// Injectable for widget tests; real network/platform by default.
  final UpdateActions? actions;

  @override
  State<UpdateCard> createState() => _UpdateCardState();
}

class _UpdateCardState extends State<UpdateCard> {
  _Phase _phase = _Phase.idle;
  UpdateCheck? _check;
  File? _apk;
  double _progress = 0;
  String? _notice;
  String _failureCode = '';

  S get s => widget.s;

  String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';
  UpdateActions get _actions => widget.actions ?? const RealUpdateActions();

  Future<void> _runCheck() async {
    setState(() {
      _phase = _Phase.checking;
      _notice = null;
      _failureCode = '';
    });
    try {
      final check = await _actions.check();
      if (!mounted) return;
      setState(() {
        _check = check;
        _phase = check.plan.kind == UpdatePlanKind.upToDate
            ? _Phase.upToDate
            : _Phase.available;
      });
    } on UpdateFailure catch (e) {
      _fail(e.code);
    } on TimeoutException {
      _fail('timeout');
    } on SocketException {
      _fail('network');
    } catch (_) {
      _fail('unknown');
    }
  }

  void _fail(String code) {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.failed;
      _failureCode = code;
    });
  }

  Future<void> _download() async {
    final check = _check;
    if (check == null) return;
    setState(() {
      _phase = _Phase.downloading;
      _progress = 0;
      _notice = null;
    });
    try {
      final apk = await _actions.download(
        check,
        onProgress: (received, total) {
          if (!mounted || total <= 0) return;
          setState(() => _progress = received / total);
        },
        onFallback: (_) {
          if (!mounted) return;
          setState(
            () => _notice = s.t(
              'تعذّر الباتش الصغير؛ يُنزّل ملف APK الكامل بدلًا منه.',
              'The small patch could not be used; downloading the full APK instead.',
            ),
          );
        },
      );
      if (!mounted) return;
      setState(() {
        _apk = apk;
        _phase = _Phase.ready;
      });
    } on UpdateFailure catch (e) {
      _fail(e.code);
    } on TimeoutException {
      _fail('timeout');
    } on SocketException {
      _fail('network');
    } catch (_) {
      _fail('unknown');
    }
  }

  Future<void> _install() async {
    final apk = _apk;
    if (apk == null) return;
    try {
      if (!await _actions.canInstall()) {
        if (!mounted) return;
        setState(
          () => _notice = s.t(
            'اسمح بتثبيت التطبيقات من Pac-Man Manga في الإعدادات، ثم ارجع واضغط تثبيت.',
            'Allow installing apps from Pac-Man Manga in Settings, then come back and tap Install.',
          ),
        );
        await _actions.openInstallSettings();
        return;
      }
      await _actions.install(apk);
    } catch (_) {
      _fail('install-failed');
    }
  }

  String get _failureText {
    final code = _failureCode;
    if (code == 'low-storage') {
      return s.t(
        'لا مساحة كافية على الجهاز لتنزيل التحديث.',
        'Not enough free space on the device for the update.',
      );
    }
    if (code.contains('mismatch') ||
        code == 'bad-manifest' ||
        code == 'bad-apk' ||
        code.startsWith('patch-failed')) {
      return s.t(
        'فشل التحقق من التحديث، ولم يُثبّت شيء. نسختك الحالية كما هي.',
        'Update verification failed; nothing was installed. Your current version is untouched.',
      );
    }
    if (code == 'http-404') {
      return s.t(
        'قناة التحديثات غير منشورة بعد؛ لا إصدار متاحًا حاليًا.',
        'The update channel is not published yet; no release is available.',
      );
    }
    if (code == 'timeout') {
      return s.errorTimeout;
    }
    return s.t(
      'تعذّر إتمام التحديث. تحقق من الاتصال وحاول مجددًا؛ التنزيل يستأنف من حيث توقف.',
      'The update could not finish. Check the connection and retry; the download resumes where it stopped.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    final plan = _check?.plan;
    final notes = _check == null
        ? ''
        : (s.ar ? _check!.manifest.notesAr : _check!.manifest.notesEn);
    Widget notice() => _notice == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _notice!,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: t.accentInk,
              ),
            ),
          );
    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SoftSurface(
                style: SoftStyle.inset,
                radius: 14,
                padding: const EdgeInsets.all(9),
                child: Icon(
                  Icons.system_update_rounded,
                  size: 20,
                  color: t.accentInk,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  s.t('التحديثات', 'Updates'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
              Text(
                '${s.version} $kCurrentVersionName',
                style: TextStyle(color: t.textSecondary, fontSize: 12.5),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            s.t(
              'فحص يدوي فقط. عند توفر إصدار أحدث يُنزّل باتش صغير لمعمارية جهازك إن طابق نسختك تمامًا، وإلا ملف APK الكامل — مع تحقق كامل قبل التثبيت.',
              'Manual check only. When a newer release exists, a small patch for your architecture downloads if it matches your version exactly, otherwise the full APK — fully verified before install.',
            ),
            style: TextStyle(
              color: t.textSecondary,
              fontSize: 12.5,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 14),
          switch (_phase) {
            _Phase.idle => FilledButton.icon(
              onPressed: _runCheck,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(s.checkForUpdates),
            ),
            _Phase.checking => Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.4),
                ),
                const SizedBox(width: 10),
                Text(s.t('جارٍ الفحص...', 'Checking...')),
              ],
            ),
            _Phase.upToDate => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t('التطبيق محدّث', 'The app is up to date'),
                  style: TextStyle(
                    color: t.accentInk,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _runCheck,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(s.checkForUpdates),
                ),
              ],
            ),
            _Phase.available => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t(
                    'تحديث متاح: ${_check!.manifest.versionName}',
                    'Update available: ${_check!.manifest.versionName}',
                  ),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    notes,
                    style: TextStyle(
                      color: t.textSecondary,
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  plan!.kind == UpdatePlanKind.patch
                      ? s.t(
                          'حجم الباتش ${_mb(plan.abiUpdate!.patch!.sizeBytes)} بدل ملف APK الكامل ${_mb(plan.abiUpdate!.fullApk.sizeBytes)}.',
                          'Patch size ${_mb(plan.abiUpdate!.patch!.sizeBytes)} instead of the full APK ${_mb(plan.abiUpdate!.fullApk.sizeBytes)}.',
                        )
                      : s.t(
                          'حجم ملف APK الكامل ${_mb(plan.abiUpdate!.fullApk.sizeBytes)}.',
                          'Full APK size ${_mb(plan.abiUpdate!.fullApk.sizeBytes)}.',
                        ),
                  style: TextStyle(
                    color: t.textSecondary,
                    fontSize: 12.5,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _download,
                  icon: const Icon(Icons.download_rounded),
                  label: Text(
                    plan.kind == UpdatePlanKind.patch
                        ? s.t('تنزيل الباتش الصغير', 'Download small patch')
                        : s.t('تنزيل ملف APK الكامل', 'Download full APK'),
                  ),
                ),
              ],
            ),
            _Phase.downloading => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t(
                    'جارٍ التنزيل ${(_progress * 100).round()}٪',
                    'Downloading ${(_progress * 100).round()}%',
                  ),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: _progress > 0 ? _progress : null,
                  minHeight: 9,
                  borderRadius: BorderRadius.circular(999),
                ),
                notice(),
              ],
            ),
            _Phase.ready => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t('التحديث جاهز ومتحقق منه', 'Update ready and verified'),
                  style: TextStyle(
                    color: t.accentInk,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                notice(),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _install,
                  icon: const Icon(Icons.install_mobile_rounded),
                  label: Text(s.t('تثبيت التحديث', 'Install update')),
                ),
              ],
            ),
            _Phase.failed => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _failureText,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _runCheck,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(s.retry),
                ),
              ],
            ),
          },
        ],
      ),
    );
  }
}
