/// Bilingual strings (Arabic first-class, English). Screens may use the
/// named getters for shared concepts or [t] for screen-local copy; both
/// languages are always provided together so no key can go missing.
class S {
  const S(this.ar);

  final bool ar;

  String t(String arabic, String english) => ar ? arabic : english;

  String get appName => t('ناون مانجا', 'noun Manga');
  String get library => t('المكتبة', 'Library');
  String get updates => t('التحديثات', 'Updates');
  String get history => t('السجل', 'History');
  String get browse => t('تصفح', 'Browse');
  String get more => t('المزيد', 'More');
  String get sources => t('المصادر', 'Sources');
  String get extensions => t('الإضافات', 'Extensions');
  String get downloads => t('التنزيلات', 'Downloads');
  String get settings => t('الإعدادات', 'Settings');
  String get stats => t('الإحصائيات', 'Statistics');
  String get backup => t('النسخ الاحتياطي', 'Backup');
  String get about => t('حول التطبيق', 'About');
  String get search => t('بحث', 'Search');
  String get searchHint => t('ابحث عن مانجا...', 'Search manga...');
  String get popular => t('الأكثر رواجًا', 'Popular');
  String get latest => t('الأحدث', 'Latest');
  String get categories => t('التصنيفات', 'Categories');
  String get all => t('الكل', 'All');
  String get defaultCategory => t('الافتراضي', 'Default');
  String get addToLibrary => t('أضف للمكتبة', 'Add to library');
  String get inLibrary => t('في المكتبة', 'In library');
  String get removeFromLibrary => t('إزالة من المكتبة', 'Remove from library');
  String get chapters => t('الفصول', 'Chapters');
  String get chapter => t('فصل', 'Chapter');
  String get continueReading => t('متابعة القراءة', 'Continue reading');
  String get startReading => t('ابدأ القراءة', 'Start reading');
  String get unread => t('غير مقروء', 'Unread');
  String get read => t('مقروء', 'Read');
  String get downloaded => t('منزّل', 'Downloaded');
  String get bookmarked => t('المحفوظة', 'Bookmarked');
  String get markRead => t('تعليم كمقروء', 'Mark as read');
  String get markUnread => t('تعليم كغير مقروء', 'Mark as unread');
  String get download => t('تنزيل', 'Download');
  String get delete => t('حذف', 'Delete');
  String get cancel => t('إلغاء', 'Cancel');
  String get retry => t('حاول مجددًا', 'Retry');
  String get save => t('حفظ', 'Save');
  String get add => t('إضافة', 'Add');
  String get rename => t('إعادة تسمية', 'Rename');
  String get sort => t('ترتيب', 'Sort');
  String get filter => t('تصفية', 'Filter');
  String get author => t('المؤلف', 'Author');
  String get artist => t('الرسام', 'Artist');
  String get status => t('الحالة', 'Status');
  String get genres => t('الأنواع', 'Genres');
  String get description => t('الوصف', 'Description');
  String get ongoing => t('مستمرة', 'Ongoing');
  String get completed => t('مكتملة', 'Completed');
  String get hiatus => t('متوقفة مؤقتًا', 'On hiatus');
  String get cancelled => t('ملغاة', 'Cancelled');
  String get unknown => t('غير معروفة', 'Unknown');
  String get emptyLibrary => t(
    'مكتبتك فارغة. تصفح المصادر وأضف مانجا لتبدأ.',
    'Your library is empty. Browse sources and add manga to begin.',
  );
  String get emptyHistory => t(
    'لا شيء في السجل بعد. ما تقرأه سيظهر هنا.',
    'Nothing in history yet. What you read will appear here.',
  );
  String get emptyUpdates => t(
    'لا تحديثات بعد. حدّث المكتبة للتحقق من فصول جديدة.',
    'No updates yet. Refresh the library to check for new chapters.',
  );
  String get checkForUpdates => t('التحقق من التحديثات', 'Check for updates');
  String get clearAll => t('مسح الكل', 'Clear all');
  String get language => t('اللغة', 'Language');
  String get auto => t('تلقائي', 'Auto');
  String get arabic => t('العربية', 'Arabic');
  String get english => t('الإنجليزية', 'English');
  String get theme => t('المظهر', 'Theme');
  String get system => t('النظام', 'System');
  String get light => t('فاتح', 'Light');
  String get dark => t('داكن', 'Dark');
  String get accent => t('لون التمييز', 'Accent colour');
  String get reader => t('القارئ', 'Reader');
  String get appearance => t('المظهر', 'Appearance');
  String get notConnected => t('غير متصل', 'Not connected');
  String get localSource => t('المصدر المحلي', 'Local source');
  String get importLocal => t('استيراد من الجهاز', 'Import from device');
  String get globalSearch => t('بحث شامل', 'Global search');
  String get pin => t('تثبيت', 'Pin');
  String get unpin => t('إلغاء التثبيت', 'Unpin');
  String get pinned => t('المثبتة', 'Pinned');
  String get page => t('صفحة', 'Page');
  String get nextChapter => t('الفصل التالي', 'Next chapter');
  String get previousChapter => t('الفصل السابق', 'Previous chapter');
  String get incognito => t('وضع التخفي', 'Incognito mode');
  String get storage => t('مساحة التخزين', 'Storage');
  String get exportBackup => t('تصدير نسخة احتياطية', 'Export backup');
  String get importBackup => t('استيراد نسخة احتياطية', 'Import backup');
  String get version => t('الإصدار', 'Version');
  String get loading => t('جارٍ التحميل...', 'Loading...');
  String get noResults => t('لا نتائج', 'No results');
  String get errorNetwork => t(
    'تعذر الاتصال. تحقق من الإنترنت وحاول مجددًا.',
    'Could not connect. Check your internet and try again.',
  );
  String get errorTimeout => t(
    'انتهت مهلة الاتصال. الشبكة بطيئة أو المصدر لا يرد؛ حاول مجددًا.',
    'The connection timed out. The network is slow or the source is not responding; try again.',
  );
  String get errorHttp => t(
    'المصدر رفض الطلب أو غير متاح حاليًا. حاول لاحقًا أو جرّب مصدرًا آخر.',
    'The source refused the request or is unavailable right now. Try later or use another source.',
  );
  String get errorDetails => t('التفاصيل التقنية', 'Technical details');
  String get errorRateLimited => t(
    'طلبات كثيرة بسرعة. انتظر قليلًا ثم حاول مجددًا.',
    'Too many requests. Wait a moment and try again.',
  );
  String get errorGeneric => t(
    'حدث خطأ غير متوقع. حاول مجددًا.',
    'Something went wrong. Please try again.',
  );
  String get errorNotFound => t('غير موجود.', 'Not found.');
  String get unofficial => t(
    'قارئ مانجا بفلاتر؛ لا يستضيف أي محتوى.',
    'A Flutter manga reader; it hosts no content.',
  );
  String get hidden => t('المخفية', 'Hidden');
  String get hide => t('إخفاء', 'Hide');
  String get restore => t('استرجاع', 'Restore');
  String get restoreAll => t('استرجاع الكل', 'Restore all');
  String get audiobooks => t('الكتب الصوتية', 'Audiobooks');
  String get audiobooksSubtitle => t(
    'استمع لكتب عربية وإنجليزية وبودكاست وملفاتك',
    'Arabic & English books, podcasts and your files',
  );
  String get continueListening => t('أكمل الاستماع', 'Continue listening');
  String get arabicPicks => t('اختيارات عربية', 'Arabic picks');
  String get englishPicks => t('اختيارات إنجليزية', 'English picks');
  String get podcasts => t('البودكاست', 'Podcasts');
  String get localAudio => t('ملفاتي الصوتية', 'My audio files');
  String get accountSources => t('مصادر بحساب', 'Account sources');
  String get savedAudio => t('المحفوظة', 'Saved');
  String get play => t('تشغيل', 'Play');
  String get pause => t('إيقاف مؤقت', 'Pause');
  String get speed => t('السرعة', 'Speed');
  String get sleepTimer => t('مؤقت النوم', 'Sleep timer');
  String get addPodcast =>
      t('أضف بودكاست برابط RSS', 'Add podcast by RSS link');
  String get addLocalAudio => t('أضف ملفات صوتية', 'Add audio files');
}
