/**
 * Digitell design tokens: a quiet, light UI. Navy is for primary actions and text,
 * orange only marks what is new or needs attention (badges, active tab, progress).
 */
export const colors = {
  brandPrimary: '#0B1F3A', // navy: primary buttons, selected chips, text
  brandSecondary: '#F26B1D', // orange accent: badges, progress, active tab
  accentText: '#B4490C', // orange that passes contrast as text on white
  accentSoft: '#FFF1E8', // orange tint behind accent text and the active tab icon
  surfacePrimary: '#FFFFFF',
  surfaceSecondary: '#F5F6F8', // screen background behind cards
  surfaceSunken: '#F1F3F6', // search boxes, segmented controls
  border: '#E3E6EB', // card hairlines
  borderStrong: '#CBD1D9', // inputs, secondary buttons
  textPrimary: '#0B1F3A',
  textSecondary: '#5B6778',
  textOnBrand: '#FFFFFF',
  success: '#1E7F3A',
  successSoft: '#E8F5EC',
  warning: '#9A5B00',
  warningSoft: '#FFF4E0',
  error: '#B42318',
  errorSoft: '#FDECEC',
  info: '#1A56A8',
  infoSoft: '#EAF1FB',
} as const;

/** 4px base grid; prefer 8/12/16/24/32. */
export const spacing = {
  xs: 4,
  sm: 8,
  md: 12,
  lg: 16,
  xl: 24,
  xxl: 32,
} as const;

export const radius = { sm: 8, md: 12, lg: 16, pill: 999 } as const;

export const type = {
  h1: { fontSize: 28, fontWeight: '700' as const, lineHeight: 34 },
  h2: { fontSize: 22, fontWeight: '700' as const, lineHeight: 28 },
  h3: { fontSize: 18, fontWeight: '600' as const, lineHeight: 24 },
  body: { fontSize: 16, fontWeight: '400' as const, lineHeight: 24 },
  label: { fontSize: 14, fontWeight: '600' as const, lineHeight: 20 },
  caption: { fontSize: 13, fontWeight: '400' as const, lineHeight: 18 },
};

/** Minimum touch target (accessibility §65). */
export const minTouch = 48;

/** Light app bars used by every stack and tab navigator. */
export const headerOptions = {
  headerStyle: { backgroundColor: colors.surfacePrimary },
  headerTintColor: colors.textPrimary,
  headerTitleStyle: { fontWeight: '600' as const, fontSize: 18 },
  headerShadowVisible: false,
};
