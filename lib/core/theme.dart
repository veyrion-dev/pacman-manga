import 'dart:io';
import 'dart:math' as math;

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show
        GlassContainer,
        GlassQuality,
        GlassTab,
        GlassTabBar,
        LiquidRoundedSuperellipse;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import '../services/image_cache.dart';
import 'models.dart';
import 'strings.dart';

/// Clear Soft UI design system (flutter_soft_ui_design skill): same-color
/// surfaces on the scaffold base, dual shadows from ONE physical light
/// source (top-left, never mirrored in RTL), one accent — noun black/white by default
/// with dark on-accent text. [SoftTokens.accentInk] is the readable amber
/// for accent text/icons on the base; yellow itself fills primary actions,
/// selected chips/segments and the bottom-bar indicator.
class SoftTokens extends ThemeExtension<SoftTokens> {
  const SoftTokens({
    required this.base,
    required this.shadowDark,
    required this.shadowLight,
    required this.inset,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
    required this.onAccent,
    required this.accentInk,
    required this.navy,
    this.radiusScale = 1,
    this.glass = true,
    this.glassQuality = 'auto',
    this.amoled = false,
    this.reduceMotion = false,
    this.haptics = true,
  });

  final Color base;
  final Color shadowDark;
  final Color shadowLight;
  final Color inset;
  final Color textPrimary;
  final Color textSecondary;
  final Color accent;
  final Color onAccent;
  final Color accentInk;
  final Color navy;

  /// Shape style scale: soft 1, sharp 0.35, pill 1.8.
  final double radiusScale;

  /// Liquid Glass material on/off (Settings toggle).
  final bool glass;
  final String glassQuality;

  /// AMOLED pure-black dark base (only affects dark themes).
  final bool amoled;

  /// User asked for reduced motion (Settings toggle).
  final bool reduceMotion;

  /// Light haptic feedback on taps (Settings toggle).
  final bool haptics;

  double radius(double r) => math.min(r * radiusScale, 999);

  /// Capsule buttons, except the sharp shape style stays angular.
  double get buttonRadius => radiusScale < 1 ? 20 * radiusScale : 999;

  static const light = SoftTokens(
    base: Color(0xFFE7EBF2),
    shadowDark: Color(0xFFC2C9D6),
    shadowLight: Color(0xFFFFFFFF),
    inset: Color(0xFFDCE2EE),
    textPrimary: Color(0xFF1B2432),
    textSecondary: Color(0xFF2F3D52),
    accent: Color(0xFFFFC21C),
    onAccent: Color(0xFF201600),
    accentInk: Color(0xFF7C4D00),
    navy: Color(0xFF1D2440),
  );

  static const dark = SoftTokens(
    base: Color(0xFF101218),
    shadowDark: Color(0xFF05070A),
    shadowLight: Color(0xFF1E222D),
    inset: Color(0xFF0A0C11),
    textPrimary: Color(0xFFF2F4F8),
    textSecondary: Color(0xFFB9C2D2),
    accent: Color(0xFFFFC21C),
    onAccent: Color(0xFF201600),
    accentInk: Color(0xFFFFD34D),
    navy: Color(0xFF0A0E1E),
  );

  List<BoxShadow> raised([double depth = 6]) => depth <= 0
      ? const []
      : [
          BoxShadow(
            // AMOLED: shadows stay subtle on the pure-black base.
            color: amoled ? shadowDark.withValues(alpha: 0.55) : shadowDark,
            offset: Offset(depth, depth),
            blurRadius: depth * 2.2,
          ),
          BoxShadow(
            color: amoled ? shadowLight.withValues(alpha: 0.5) : shadowLight,
            offset: Offset(-depth, -depth),
            blurRadius: depth * 2.2,
          ),
        ];

  @override
  SoftTokens copyWith({
    Color? base,
    Color? shadowDark,
    Color? shadowLight,
    Color? inset,
    Color? textPrimary,
    Color? textSecondary,
    Color? accent,
    Color? onAccent,
    Color? accentInk,
    Color? navy,
    double? radiusScale,
    bool? glass,
    String? glassQuality,
    bool? amoled,
    bool? reduceMotion,
    bool? haptics,
  }) => SoftTokens(
    base: base ?? this.base,
    shadowDark: shadowDark ?? this.shadowDark,
    shadowLight: shadowLight ?? this.shadowLight,
    inset: inset ?? this.inset,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    accentInk: accentInk ?? this.accentInk,
    navy: navy ?? this.navy,
    radiusScale: radiusScale ?? this.radiusScale,
    glass: glass ?? this.glass,
    glassQuality: glassQuality ?? this.glassQuality,
    amoled: amoled ?? this.amoled,
    reduceMotion: reduceMotion ?? this.reduceMotion,
    haptics: haptics ?? this.haptics,
  );

  @override
  SoftTokens lerp(ThemeExtension<SoftTokens>? other, double t) {
    if (other is! SoftTokens) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return SoftTokens(
      base: c(base, other.base),
      shadowDark: c(shadowDark, other.shadowDark),
      shadowLight: c(shadowLight, other.shadowLight),
      inset: c(inset, other.inset),
      textPrimary: c(textPrimary, other.textPrimary),
      textSecondary: c(textSecondary, other.textSecondary),
      accent: c(accent, other.accent),
      onAccent: c(onAccent, other.onAccent),
      accentInk: c(accentInk, other.accentInk),
      navy: c(navy, other.navy),
      radiusScale: radiusScale + (other.radiusScale - radiusScale) * t,
      glass: t < 0.5 ? glass : other.glass,
      glassQuality: t < 0.5 ? glassQuality : other.glassQuality,
      amoled: t < 0.5 ? amoled : other.amoled,
      reduceMotion: t < 0.5 ? reduceMotion : other.reduceMotion,
      haptics: t < 0.5 ? haptics : other.haptics,
    );
  }
}

extension SoftContext on BuildContext {
  SoftTokens get soft =>
      Theme.of(this).extension<SoftTokens>() ?? SoftTokens.light;
}

const _font = 'NotoKufiArabic';
const _fontFallback = ['NotoNaskhArabic', 'Roboto'];
const _labelStyle = TextStyle(
  fontFamily: _font,
  fontFamilyFallback: _fontFallback,
  fontWeight: FontWeight.w700,
);

/// One selectable colour theme (light + dark Soft UI tokens).
class AppThemeDef {
  const AppThemeDef({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.light,
    required this.dark,
  });

  final String id;
  final String nameAr;
  final String nameEn;
  final SoftTokens light;
  final SoftTokens dark;

  String name(bool ar) => ar ? nameAr : nameEn;
}

Color _shift(Color color, double amount) {
  final hsl = HSLColor.fromColor(color);
  return hsl.withLightness((hsl.lightness + amount).clamp(0.0, 1.0)).toColor();
}

SoftTokens _tokens({
  required bool dark,
  required Color base,
  required Color accent,
  required Color onAccent,
  required Color accentInk,
  required Color navy,
}) => SoftTokens(
  base: base,
  shadowDark: _shift(base, dark ? -0.055 : -0.11),
  shadowLight: _shift(base, dark ? 0.055 : 0.045),
  inset: _shift(base, dark ? -0.03 : -0.035),
  textPrimary: dark ? const Color(0xFFF2F4F8) : const Color(0xFF1B2432),
  textSecondary: dark ? const Color(0xFFB9C2D2) : const Color(0xFF2F3D52),
  accent: accent,
  onAccent: onAccent,
  accentInk: accentInk,
  navy: navy,
);

/// Selectable themes (Ahmed's order: different colours AND shapes —
/// shapes are the separate soft/sharp/pill style in Settings).
final List<AppThemeDef> appThemes = [
  const AppThemeDef(
    id: 'noun',
    nameAr: 'نون أبيض وأسود',
    nameEn: 'noun Black & White',
    light: SoftTokens(
      base: Color(0xFFFFFFFF),
      shadowDark: Color(0xFFD9D9D9),
      shadowLight: Color(0xFFFFFFFF),
      inset: Color(0xFFF2F2F2),
      textPrimary: Color(0xFF0A0A0A),
      textSecondary: Color(0xFF4D4D4D),
      accent: Color(0xFF0A0A0A),
      onAccent: Color(0xFFFFFFFF),
      accentInk: Color(0xFF0A0A0A),
      navy: Color(0xFF0A0A0A),
    ),
    dark: SoftTokens(
      base: Color(0xFF0A0A0A),
      shadowDark: Color(0xFF000000),
      shadowLight: Color(0xFF262626),
      inset: Color(0xFF161616),
      textPrimary: Color(0xFFFFFFFF),
      textSecondary: Color(0xFFBFBFBF),
      accent: Color(0xFFFFFFFF),
      onAccent: Color(0xFF0A0A0A),
      accentInk: Color(0xFFFFFFFF),
      navy: Color(0xFF000000),
    ),
  ),
  const AppThemeDef(
    id: 'pacman',
    nameAr: 'أصفر',
    nameEn: 'Yellow',
    light: SoftTokens.light,
    dark: SoftTokens.dark,
  ),
  AppThemeDef(
    id: 'midnight',
    nameAr: 'أزرق منتصف الليل',
    nameEn: 'Midnight Blue',
    light: _tokens(
      dark: false,
      base: const Color(0xFFE3EAF6),
      accent: const Color(0xFF2B62E8),
      onAccent: Colors.white,
      accentInk: const Color(0xFF174EA6),
      navy: const Color(0xFF101A33),
    ),
    dark: _tokens(
      dark: true,
      base: const Color(0xFF0C1322),
      accent: const Color(0xFF4D84FF),
      onAccent: const Color(0xFF0B1224),
      accentInk: const Color(0xFF9DBDFF),
      navy: const Color(0xFF0B1224),
    ),
  ),
  AppThemeDef(
    id: 'sakura',
    nameAr: 'وردي ساكورا',
    nameEn: 'Sakura Pink',
    light: _tokens(
      dark: false,
      base: const Color(0xFFF7E7EE),
      accent: const Color(0xFFFF6FA5),
      onAccent: const Color(0xFF2B0A16),
      accentInk: const Color(0xFFA4134F),
      navy: const Color(0xFF331423),
    ),
    dark: _tokens(
      dark: true,
      base: const Color(0xFF190F15),
      accent: const Color(0xFFFF7BAC),
      onAccent: const Color(0xFF2B0A16),
      accentInk: const Color(0xFFFFB3CC),
      navy: const Color(0xFF1D0F16),
    ),
  ),
  AppThemeDef(
    id: 'emerald',
    nameAr: 'أخضر زمردي',
    nameEn: 'Emerald',
    light: _tokens(
      dark: false,
      base: const Color(0xFFE2EFE7),
      accent: const Color(0xFF0B7A44),
      onAccent: Colors.white,
      accentInk: const Color(0xFF0B6B3A),
      navy: const Color(0xFF0C2B1C),
    ),
    dark: _tokens(
      dark: true,
      base: const Color(0xFF0D1912),
      accent: const Color(0xFF17B978),
      onAccent: const Color(0xFF04240F),
      accentInk: const Color(0xFF5FD68F),
      navy: const Color(0xFF0A1F14),
    ),
  ),
  AppThemeDef(
    id: 'crimson',
    nameAr: 'أحمر قرمزي',
    nameEn: 'Crimson',
    light: _tokens(
      dark: false,
      base: const Color(0xFFF6E6E8),
      accent: const Color(0xFFD92D3A),
      onAccent: Colors.white,
      accentInk: const Color(0xFFA4131F),
      navy: const Color(0xFF330F14),
    ),
    dark: _tokens(
      dark: true,
      base: const Color(0xFF190E11),
      accent: const Color(0xFFD92D3A),
      onAccent: Colors.white,
      accentInk: const Color(0xFFFF9AA2),
      navy: const Color(0xFF1E0C10),
    ),
  ),
  AppThemeDef(
    id: 'violet',
    nameAr: 'بنفسجي',
    nameEn: 'Violet',
    light: _tokens(
      dark: false,
      base: const Color(0xFFEAE6F7),
      accent: const Color(0xFF6D4BD8),
      onAccent: Colors.white,
      accentInk: const Color(0xFF4B2FBF),
      navy: const Color(0xFF1D1438),
    ),
    dark: _tokens(
      dark: true,
      base: const Color(0xFF130F20),
      accent: const Color(0xFF8B6FFF),
      onAccent: const Color(0xFF150F28),
      accentInk: const Color(0xFFB9A7FF),
      navy: const Color(0xFF150F28),
    ),
  ),
];

AppThemeDef themeById(String id) =>
    appThemes.firstWhere((t) => t.id == id, orElse: () => appThemes.first);

double shapeRadiusScale(String shapeStyle) => switch (shapeStyle) {
  'sharp' => 0.35,
  'pill' => 1.8,
  _ => 1.0,
};

ThemeData buildTheme({
  required bool dark,
  String themeId = 'noun',
  String shapeStyle = 'soft',
  bool liquidGlass = true,
  String glassQuality = 'auto',
  bool amoled = false,
  bool reduceMotion = false,
  bool haptics = true,
}) {
  final def = themeById(themeId);
  var t = (dark ? def.dark : def.light).copyWith(
    radiusScale: shapeRadiusScale(shapeStyle),
    glass: liquidGlass,
    glassQuality: glassQuality,
    amoled: amoled,
    reduceMotion: reduceMotion,
    haptics: haptics,
  );
  if (dark && amoled) {
    // AMOLED: pure-black base, near-black inset, subtle shadows.
    // Accent/text colours keep the chosen theme's identity.
    t = t.copyWith(
      base: const Color(0xFF000000),
      inset: const Color(0xFF0A0A0C),
      shadowDark: const Color(0xFF000000),
      shadowLight: const Color(0xFF1C1C20),
      navy: const Color(0xFF050507),
    );
  }
  final scheme = ColorScheme(
    brightness: dark ? Brightness.dark : Brightness.light,
    primary: t.accent,
    onPrimary: t.onAccent,
    primaryContainer: t.accent,
    onPrimaryContainer: t.onAccent,
    secondary: t.accentInk,
    onSecondary: dark ? t.onAccent : Colors.white,
    secondaryContainer: t.inset,
    onSecondaryContainer: t.textPrimary,
    tertiary: t.navy,
    onTertiary: Colors.white,
    error: dark ? const Color(0xFFFF9A8A) : const Color(0xFFB42318),
    onError: dark ? const Color(0xFF3A0A06) : Colors.white,
    surface: t.base,
    onSurface: t.textPrimary,
    onSurfaceVariant: t.textSecondary,
    surfaceContainerHighest: t.inset,
    outline: t.shadowDark,
    outlineVariant: t.shadowDark,
  );
  final base = dark ? ThemeData.dark() : ThemeData.light();
  return base.copyWith(
    colorScheme: scheme,
    extensions: [t],
    scaffoldBackgroundColor: t.base,
    canvasColor: t.base,
    textTheme: base.textTheme
        .apply(
          fontFamily: _font,
          fontFamilyFallback: _fontFallback,
          bodyColor: t.textPrimary,
          displayColor: t.textPrimary,
        )
        .copyWith(
          titleMedium: base.textTheme.titleMedium?.copyWith(
            fontFamily: _font,
            fontFamilyFallback: _fontFallback,
            color: t.textPrimary,
            fontWeight: FontWeight.w700,
          ),
          titleSmall: base.textTheme.titleSmall?.copyWith(
            fontFamily: _font,
            fontFamilyFallback: _fontFallback,
            color: t.textPrimary,
            fontWeight: FontWeight.w700,
          ),
          bodyMedium: base.textTheme.bodyMedium?.copyWith(
            fontFamily: _font,
            fontFamilyFallback: _fontFallback,
            color: t.textPrimary,
          ),
          bodySmall: base.textTheme.bodySmall?.copyWith(
            fontFamily: _font,
            fontFamilyFallback: _fontFallback,
            color: t.textSecondary,
          ),
          labelLarge: base.textTheme.labelLarge?.copyWith(
            fontFamily: _font,
            fontFamilyFallback: _fontFallback,
            color: t.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    appBarTheme: AppBarTheme(
      backgroundColor: t.glass ? t.base.withValues(alpha: 0.72) : t.base,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: t.textPrimary,
      titleTextStyle: TextStyle(
        fontFamily: _font,
        fontFamilyFallback: _fontFallback,
        fontSize: 28,
        fontWeight: FontWeight.w800,
        color: t.textPrimary,
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: t.accentInk,
      unselectedLabelColor: t.textSecondary,
      indicatorColor: t.accent,
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: Colors.transparent,
      labelStyle: _labelStyle,
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: t.glass ? t.base.withValues(alpha: 0.55) : t.base,
      selectedColor: t.accent,
      checkmarkColor: t.onAccent,
      side: BorderSide.none,
      elevation: 3,
      pressElevation: 1,
      shadowColor: t.shadowDark,
      labelStyle: _labelStyle.copyWith(color: t.textPrimary),
      secondaryLabelStyle: _labelStyle.copyWith(color: t.onAccent),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? t.accent : t.base,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? t.onAccent : t.textPrimary,
        ),
        side: WidgetStatePropertyAll(BorderSide(color: t.shadowDark)),
        textStyle: const WidgetStatePropertyAll(_labelStyle),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: t.accent,
        foregroundColor: t.onAccent,
        minimumSize: const Size(48, 52),
        elevation: 0,
        textStyle: _labelStyle.copyWith(
          fontWeight: FontWeight.w800,
          fontSize: 15,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(t.buttonRadius),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: t.accentInk,
        textStyle: _labelStyle,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: t.textPrimary,
        backgroundColor: t.glass ? t.base.withValues(alpha: 0.5) : t.base,
        side: BorderSide(color: t.shadowDark, width: 1.4),
        minimumSize: const Size(48, 52),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(t.buttonRadius),
        ),
        textStyle: _labelStyle,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.glass ? t.inset.withValues(alpha: 0.55) : t.inset,
      hintStyle: TextStyle(
        color: t.textSecondary,
        fontFamily: _font,
        fontFamilyFallback: _fontFallback,
      ),
      prefixIconColor: t.accentInk,
      suffixIconColor: t.textSecondary,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(t.buttonRadius),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(t.buttonRadius),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(t.buttonRadius),
        borderSide: BorderSide(color: t.accentInk, width: 1.6),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? t.onAccent : t.base,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? t.accent : t.inset,
      ),
      trackOutlineColor: WidgetStatePropertyAll(t.shadowDark),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? t.accent : t.inset,
      ),
      checkColor: WidgetStatePropertyAll(t.onAccent),
      side: BorderSide(color: t.shadowDark),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: t.accent,
      inactiveTrackColor: t.inset,
      thumbColor: t.accentInk,
      overlayColor: t.accent.withValues(alpha: 0.18),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: t.accentInk,
      linearTrackColor: t.inset,
      circularTrackColor: t.inset,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: t.base,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(t.radius(32)),
      ),
      titleTextStyle: TextStyle(
        fontFamily: _font,
        fontFamilyFallback: _fontFallback,
        fontSize: 18,
        fontWeight: FontWeight.w800,
        color: t.textPrimary,
      ),
      contentTextStyle: TextStyle(
        fontFamily: _font,
        fontFamilyFallback: _fontFallback,
        color: t.textPrimary,
        height: 1.55,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: t.glass ? t.base.withValues(alpha: 0.88) : t.base,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: t.shadowLight,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: t.navy,
      contentTextStyle: const TextStyle(
        fontFamily: _font,
        fontFamilyFallback: _fontFallback,
        color: Colors.white,
        fontWeight: FontWeight.w600,
      ),
      actionTextColor: t.accent,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: t.accentInk,
      textColor: t.textPrimary,
      subtitleTextStyle: TextStyle(
        color: t.textSecondary,
        fontSize: 12.5,
        fontFamily: _font,
        fontFamilyFallback: _fontFallback,
      ),
    ),
    iconTheme: IconThemeData(color: t.textPrimary),
    dividerTheme: DividerThemeData(color: t.shadowDark, thickness: 1),
  );
}

bool isDark(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

/// Same-color rule: surfaces ARE the scaffold base; shadows separate them.
Color cardColor(BuildContext context) => context.soft.base;

List<BoxShadow> softShadow(BuildContext context, [double depth = 5]) =>
    context.soft.raised(depth);

/// Press-scale 0.97 with spring-back, no ripple.
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.soft;
    final reduceMotion =
        tokens.reduceMotion || MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap == null
          ? null
          : () {
              if (tokens.haptics) HapticFeedback.lightImpact();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down && !reduceMotion ? 0.97 : 1,
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: const Cubic(0.34, 1.4, 0.64, 1),
        child: widget.child,
      ),
    );
  }
}

enum SoftStyle { raised, inset, flat }

/// Liquid Glass surface language (Ahmed's order, iPhone-style):
/// translucent tinted fill, gradient sheen (fake refraction), 1px
/// specular edge highlight brighter at the top, soft dual shadows.
/// List rows use this faked material (no per-row BackdropFilter, so
/// scrolling stays jank-free on midrange phones); floating surfaces
/// use [GlassSurface] with real backdrop blur.
class SoftSurface extends StatelessWidget {
  const SoftSurface({
    super.key,
    required this.child,
    this.style = SoftStyle.raised,
    this.depth = 6,
    this.radius = 28,
    this.padding,
    this.borderColor,
  });

  final Widget child;
  final SoftStyle style;
  final double depth;
  final double radius;
  final EdgeInsets? padding;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    final r = t.radius(radius);
    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);
    final inner = Material(type: MaterialType.transparency, child: content);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final decoration = BoxDecoration(
      color: t.glass ? null : (style == SoftStyle.inset ? t.inset : t.base),
      gradient: t.glass
          ? LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: style == SoftStyle.inset
                  ? [
                      t.inset.withValues(alpha: dark ? 0.62 : 0.55),
                      t.base.withValues(alpha: dark ? 0.5 : 0.42),
                    ]
                  : [
                      Color.alphaBlend(
                        Colors.white.withValues(alpha: dark ? 0.10 : 0.16),
                        t.base,
                      ).withValues(alpha: dark ? 0.66 : 0.82),
                      t.base.withValues(alpha: dark ? 0.52 : 0.72),
                    ],
            )
          : null,
      borderRadius: BorderRadius.circular(r),
      border: borderColor == null
          ? null
          : Border.all(color: borderColor!, width: 1.5),
      boxShadow: style == SoftStyle.raised ? t.raised(depth) : const [],
    );
    Widget body = ClipRRect(
      borderRadius: BorderRadius.circular(r),
      child: style == SoftStyle.inset
          ? CustomPaint(
              foregroundPainter: _InsetPainter(
                radius: r,
                dark: t.shadowDark,
                light: t.shadowLight,
              ),
              child: inner,
            )
          : inner,
    );
    if (t.glass) {
      body = CustomPaint(
        foregroundPainter: _SpecularEdgePainter(radius: r, dark: dark),
        child: body,
      );
    }
    return RepaintBoundary(
      child: Container(decoration: decoration, child: body),
    );
  }
}

/// Real Liquid Glass for floating/overlay surfaces only (bottom bar,
/// reader controls): backdrop blur clipped to the shape, translucent
/// tint, specular edge. Blur sigma is capped for midrange GPUs.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 30,
    this.padding,
    this.sigma = 18,
    this.tint,
    this.qualityCap,
  });

  final Widget child;
  final double radius;
  final EdgeInsets? padding;
  final double sigma;
  final Color? tint;

  /// Cap shader quality (top bars use 'standard' to guard Helio
  /// G100-class GPUs; bottom bar keeps premium).
  final String? qualityCap;

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    final r = t.radius(radius);
    final fill = (tint ?? t.base).withValues(alpha: t.glass ? 0.55 : 1);
    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);
    if (t.glass) {
      // liquid_glass_widgets 1.35.0 (MIT): real shader glass on
      // floating surfaces only. Premium by default here; the user's
      // quality setting can cap it, and adaptiveQuality in wrap()
      // benchmarks the device and degrades gracefully.
      final quality = switch (qualityCap ?? t.glassQuality) {
        'standard' => GlassQuality.standard,
        'minimal' => GlassQuality.minimal,
        _ => GlassQuality.premium,
      };
      return RepaintBoundary(
        child: GlassContainer(
          shape: LiquidRoundedSuperellipse(borderRadius: r),
          quality: quality,
          useOwnLayer: true,
          padding: padding,
          child: child,
        ),
      );
    }
    final body = Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(r),
        boxShadow: t.raised(5),
      ),
      child: content,
    );
    return RepaintBoundary(child: body);
  }
}

/// 1px specular edge: bright at the top (light source), fading down —
/// the Liquid Glass rim highlight.
class _SpecularEdgePainter extends CustomPainter {
  const _SpecularEdgePainter({required this.radius, required this.dark});

  final double radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(0.6);
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: dark ? 0.42 : 0.85),
          Colors.white.withValues(alpha: dark ? 0.10 : 0.25),
          Colors.white.withValues(alpha: dark ? 0.22 : 0.45),
        ],
        stops: const [0, 0.55, 1],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_SpecularEdgePainter old) =>
      old.radius != radius || old.dark != dark;
}

class _InsetPainter extends CustomPainter {
  const _InsetPainter({
    required this.radius,
    required this.dark,
    required this.light,
  });

  final double radius;
  final Color dark;
  final Color light;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    void frame(Color color, Offset shift) {
      final outer = Path()..addRect(rect.inflate(24));
      final inner = Path()
        ..addRRect(
          RRect.fromRectAndRadius(rect.shift(shift), Radius.circular(radius)),
        );
      final hollow = Path.combine(PathOperation.difference, outer, inner);
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
      canvas.drawPath(
        hollow,
        Paint()
          ..color = color
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.restore();
    }

    frame(dark, const Offset(3, 3));
    frame(light, const Offset(-3, -3));
  }

  @override
  bool shouldRepaint(_InsetPainter old) =>
      old.radius != radius || old.dark != dark || old.light != light;
}

class SoftCard extends StatelessWidget {
  const SoftCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 24,
    this.depth = 4,
    this.style = SoftStyle.raised,
  });

  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final double depth;
  final SoftStyle style;

  @override
  Widget build(BuildContext context) => SoftSurface(
    style: style,
    depth: depth,
    radius: radius,
    padding: padding,
    child: child,
  );
}

/// noun mark: original faceless white silhouette head in profile on
/// black (inspired by Ahmed's reference image, redrawn simplified).
class NounMark extends StatelessWidget {
  const NounMark({super.key, this.size = 54, this.onDark = true});

  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(size, size),
    painter: _NounMarkPainter(onDark: onDark),
  );
}

typedef PacMark = NounMark;

class _NounMarkPainter extends CustomPainter {
  const _NounMarkPainter({required this.onDark});
  final bool onDark;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    canvas.scale(s, s);
    // black rounded field
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 100, 100),
        const Radius.circular(24),
      ),
      Paint()
        ..color = onDark ? const Color(0xFF000000) : const Color(0xFF0A0A0A),
    );
    // stars
    final star = Paint()..color = Colors.white.withValues(alpha: 0.75);
    for (final (x, y, r) in [
      (18.0, 16.0, 1.6),
      (84.0, 12.0, 1.2),
      (90.0, 34.0, 1.0),
    ]) {
      canvas.drawCircle(Offset(x, y), r, star);
    }
    // silhouette profile facing left: hood dome, brow, nose cut, jaw
    final head = Path()
      ..moveTo(38, 88)
      ..lineTo(40, 66)
      ..lineTo(30, 62)
      ..lineTo(31, 50)
      ..cubicTo(30, 44, 33, 40, 36, 36)
      ..cubicTo(40, 20, 52, 12, 66, 13)
      ..cubicTo(82, 14, 90, 26, 89, 44)
      ..cubicTo(88, 60, 84, 72, 80, 88)
      ..close();
    canvas.drawPath(head, Paint()..color = Colors.white);
    // jaw shadow hatching cut
    final shade = Paint()
      ..color = const Color(0xFF9A9A9A)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 4; i++) {
      canvas.drawLine(
        Offset(44 + i * 4.0, 64 + i * 2.0),
        Offset(56 + i * 4.0, 58 + i * 2.0),
        shade,
      );
    }
    // neck shadow wedge
    final wedge = Path()
      ..moveTo(52, 88)
      ..lineTo(62, 62)
      ..lineTo(70, 88)
      ..close();
    canvas.drawPath(wedge, Paint()..color = const Color(0xFFD9D9D9));
  }

  @override
  bool shouldRepaint(_NounMarkPainter old) => old.onDark != onDark;
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.message,
    this.action,
    this.detail = '',
  });

  final IconData icon;
  final String message;
  final Widget? action;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SoftSurface(
              style: SoftStyle.inset,
              radius: 999,
              padding: const EdgeInsets.all(22),
              child: Icon(icon, size: 44, color: t.accentInk),
            ),
            const SizedBox(height: 18),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: t.textSecondary,
                fontSize: 15,
                height: 1.55,
              ),
            ),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: t.textSecondary.withValues(alpha: 0.75),
                  fontSize: 11,
                  height: 1.4,
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

class ErrorState extends StatelessWidget {
  const ErrorState({
    super.key,
    required this.s,
    required this.message,
    required this.onRetry,
    this.detail = '',
  });

  final S s;
  final String message;
  final VoidCallback onRetry;

  /// Raw technical detail, rendered small under the friendly message.
  final String detail;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.cloud_off_rounded,
      message: message,
      detail: detail,
      action: FilledButton.icon(
        onPressed: onRetry,
        icon: const Icon(Icons.refresh_rounded),
        label: Text(s.retry),
      ),
    );
  }
}

/// Manga cover: disk-cached (survives scroll/restart), source headers,
/// bounded concurrency; placeholder only while loading, distinct error.
///
/// [hideCoversGlobal] / [dataSaverGlobal] mirror the user's settings
/// (set from main.dart's builder on every settings change) so every
/// cover honours them without threading settings through each screen
/// or creating an import cycle. A widget may override either per
/// instance via [CoverImage.hideCover] / [CoverImage.dataSaver].
///
/// Data saver has no connectivity plugin behind it: while it is on,
/// covers are cache-only on ANY connection (a cache miss shows the
/// generated title cover instead of fetching) and reader preload
/// drops to 1 (AppSettings.effectivePreload).
class CoverImage extends StatefulWidget {
  const CoverImage({
    super.key,
    required this.manga,
    this.radius = 22,
    this.headers = const {},
    this.hideCover,
    this.dataSaver,
  });
  final MangaItem manga;
  final double radius;
  final Map<String, String> headers;

  /// Per-instance override; null follows [hideCoversGlobal].
  final bool? hideCover;

  /// Per-instance override; null follows [dataSaverGlobal].
  final bool? dataSaver;

  static bool hideCoversGlobal = false;
  static bool dataSaverGlobal = false;

  bool get hideEffective => hideCover ?? hideCoversGlobal;
  bool get dataSaverEffective => dataSaver ?? dataSaverGlobal;

  @override
  State<CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends State<CoverImage> {
  Future<File>? _future;
  bool _loadedHide = false;
  bool _loadedDataSaver = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CoverImage old) {
    super.didUpdateWidget(old);
    // Globals may have flipped with a settings change even when this
    // widget's own parameters are unchanged.
    if (old.manga.coverUrl != widget.manga.coverUrl ||
        _loadedHide != widget.hideEffective ||
        _loadedDataSaver != widget.dataSaverEffective) {
      _load();
    }
  }

  void _load() {
    _loadedHide = widget.hideEffective;
    _loadedDataSaver = widget.dataSaverEffective;
    final url = widget.manga.coverUrl;
    _future = url.isEmpty || _loadedHide
        ? null
        : appImageCache.fileFor(
            url,
            headers: widget.headers,
            cacheOnly: _loadedDataSaver,
            thumbnailWidth: 360,
          );
  }

  /// Generated title cover: deterministic gradient from the title hash,
  /// big title text and the noun mark. Used for hide-covers, missing
  /// covers, data-saver cache misses and load errors alike.
  Widget _generatedCover() {
    final manga = widget.manga;
    const palettes = <(Color, Color)>[
      (Color(0xFF0A0A0A), Color(0xFF2B2B2B)),
      (Color(0xFF1A1A1A), Color(0xFF3D3D3D)),
      (Color(0xFF000000), Color(0xFF262626)),
      (Color(0xFF242424), Color(0xFF4D4D4D)),
    ];
    var hash = 0;
    for (final unit in manga.title.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    final (from, to) = palettes[hash % palettes.length];
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [from, to],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          if (w < 64) {
            return const Center(child: NounMark(size: 28));
          }
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  NounMark(size: w > 150 ? 52 : 40),
                  const SizedBox(height: 10),
                  Flexible(
                    child: Text(
                      manga.title,
                      textAlign: TextAlign.center,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: w > 150 ? 20 : (w > 100 ? 16 : 13),
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final manga = widget.manga;
    Widget image;
    if (widget.hideEffective) {
      image = _generatedCover();
    } else if (manga.coverPath.isNotEmpty &&
        File(manga.coverPath).existsSync()) {
      image = Image.file(
        File(manga.coverPath),
        fit: BoxFit.cover,
        cacheWidth: 360,
        errorBuilder: (_, _, _) => _generatedCover(),
      );
    } else if (_future != null) {
      image = FutureBuilder<File>(
        future: _future,
        builder: (context, snap) {
          // Cache miss under data saver and load errors both land on
          // the generated cover; loading shows it too (no spinner
          // flash in grids).
          if (snap.hasError || !snap.hasData) return _generatedCover();
          return Image.file(
            snap.data!,
            fit: BoxFit.cover,
            cacheWidth: 360,
            errorBuilder: (_, _, _) => _generatedCover(),
          );
        },
      );
    } else {
      image = _generatedCover();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: image,
    );
  }
}

class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count, this.icon});

  final int count;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final t = context.soft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: t.accent,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: t.onAccent),
            const SizedBox(width: 3),
          ],
          Text(
            '$count',
            style: TextStyle(
              color: t.onAccent,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

/// Clearance scrollable content needs above the floating tab bar,
/// including the system navigation-bar inset (gesture / 3-button).
/// v1.1.0 clipped tab labels under the system bar on Galaxy S25
/// (edge-to-edge, fixed 20px margin ignored viewPadding).
double bottomBarClearance(BuildContext context) =>
    112 + MediaQuery.viewPaddingOf(context).bottom;

/// Floating Soft UI bottom bar: raised same-color surface, spring-sliding
/// yellow indicator, selected icon/label in dark on-accent.
class GlassBottomBar extends StatelessWidget {
  const GlassBottomBar({
    super.key,
    required this.index,
    required this.onChanged,
    required this.items,
  });

  final int index;
  final ValueChanged<int> onChanged;
  final List<({IconData icon, IconData activeIcon, String label})> items;

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    final navInset = MediaQuery.viewPaddingOf(context).bottom;
    if (t.glass) {
      // Package tab bar: premium glass platter + jelly indicator.
      // Sit fully above the system navigation bar.
      return Padding(
        padding: EdgeInsets.only(bottom: navInset),
        child: GlassTabBar.bottom(
          tabs: [
            for (var i = 0; i < items.length; i++)
              GlassTab(
                icon: Icon(i == index ? items[i].activeIcon : items[i].icon),
                label: items[i].label,
              ),
          ],
          selectedIndex: index,
          onTabSelected: onChanged,
          horizontalPadding: 16,
          verticalPadding: 20,
          barHeight: 68,
          barBorderRadius: t.radius(30),
          indicatorColor: t.accent,
          selectedIconColor: t.onAccent,
          selectedLabelColor: t.onAccent,
          unselectedIconColor: t.textSecondary,
          unselectedLabelColor: t.textSecondary,
          quality: switch (t.glassQuality) {
            'standard' => GlassQuality.standard,
            'minimal' => GlassQuality.minimal,
            _ => GlassQuality.premium,
          },
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + navInset),
      child: GlassSurface(
        radius: 30,
        child: SizedBox(
          height: 68,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final slot = constraints.maxWidth / items.length;
              final rtl = Directionality.of(context) == TextDirection.rtl;
              final indicatorStart = rtl
                  ? constraints.maxWidth - slot * (index + 1)
                  : slot * index;
              return Stack(
                children: [
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 420),
                    curve: const Cubic(0.34, 1.4, 0.64, 1),
                    left: indicatorStart + 6,
                    top: 8,
                    width: slot - 12,
                    height: 52,
                    child: Container(
                      decoration: BoxDecoration(
                        color: t.accent,
                        borderRadius: BorderRadius.circular(t.radius(22)),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < items.length; i++)
                        Expanded(
                          child: Semantics(
                            button: true,
                            selected: i == index,
                            label: items[i].label,
                            child: PressScale(
                              onTap: () => onChanged(i),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    i == index
                                        ? items[i].activeIcon
                                        : items[i].icon,
                                    size: 24,
                                    color: i == index
                                        ? t.onAccent
                                        : t.textSecondary,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    items[i].label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: i == index
                                          ? FontWeight.w800
                                          : FontWeight.w500,
                                      color: i == index
                                          ? t.onAccent
                                          : t.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String formatDate(int ms, S s) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return s.t('اليوم', 'Today');
  if (diff == 1) return s.t('أمس', 'Yesterday');
  return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
}
