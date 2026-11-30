import Ionicons from '@expo/vector-icons/Ionicons';
import { router } from 'expo-router';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { useAuth, type BusinessStatus } from '@/lib/auth';
import { toneColors } from '@/components/ui';
import { colors, minTouch, radius, spacing, type } from '@/theme/tokens';

const STATUS_TEXT: Partial<Record<BusinessStatus, { title: string; hint: string; tone: 'info' | 'warning' | 'error' }>> = {
  applied: {
    title: 'Waiting for Digitell’s approval',
    hint: 'You can set up your catalogue now. Customers can join once your business is approved, usually within 2 working days.',
    tone: 'info',
  },
  needs_info: {
    title: 'Digitell needs more information',
    hint: 'See the note below, then send your application again from Settings.',
    tone: 'warning',
  },
  suspended: {
    title: 'Your business is paused',
    hint: 'Customers can’t see your catalogue or send enquiries right now. Contact Digitell support.',
    tone: 'error',
  },
};

const BANNER_ICON = { info: 'time-outline', warning: 'alert-circle-outline', error: 'pause-circle-outline' } as const;

/** Tells the owner and staff why customers can't reach the business yet. */
export function BusinessStatusBanner() {
  const { workplace } = useAuth();
  const s = workplace && STATUS_TEXT[workplace.status];
  if (!s) return null;
  const c = toneColors(s.tone);
  return (
    <View style={[styles.banner, { backgroundColor: c.bg }]} accessibilityLiveRegion="polite">
      <Ionicons name={BANNER_ICON[s.tone]} size={22} color={c.fg} />
      <View style={{ flex: 1, gap: 2 }}>
        <Text style={[type.body, { color: c.fg, fontWeight: '600' }]}>{s.title}</Text>
        <Text style={[type.caption, { color: colors.textPrimary }]}>{s.hint}</Text>
        {workplace?.statusNote ? (
          <Text style={[type.caption, { color: colors.textPrimary, fontStyle: 'italic' }]}>“{workplace.statusNote}”</Text>
        ) : null}
      </View>
    </View>
  );
}

/**
 * Header title showing which shop (customers) or business (staff) the screens are about.
 * Tapping it opens the switcher when there is more than one to choose from.
 */
export function BusinessTitle({ staff }: { staff?: boolean }) {
  const { shop, shops, workplace, workplaces } = useAuth();
  const name = staff ? workplace?.name : shop ? shop.name : 'Digitell';
  const sub = staff ? 'Staff' : shop?.asBusinessName ? `Buying for ${shop.asBusinessName}` : null;
  const choices = shops.length + workplaces.length;
  const content = (
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: 4, maxWidth: 240 }}>
      <View style={{ flexShrink: 1 }}>
        <Text style={[type.h3, { color: colors.textPrimary, fontWeight: '700' }]} numberOfLines={1}>
          {name ?? 'Digitell'}
        </Text>
        {sub && (
          <Text style={[type.caption, { color: colors.textSecondary }]} numberOfLines={1}>
            {sub}
          </Text>
        )}
      </View>
      {choices > 1 && <Ionicons name="chevron-down" size={18} color={colors.textPrimary} />}
    </View>
  );
  if (choices <= 1) return content;
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={`${name}. Switch business`}
      onPress={() => router.push('/switch')}
      hitSlop={8}
      style={{ minHeight: minTouch, justifyContent: 'center' }}>
      {content}
    </Pressable>
  );
}

/** A selectable card in a list of businesses. */
export function BusinessChoice({
  title,
  subtitle,
  selected,
  badge,
  onPress,
}: {
  title: string;
  subtitle?: string | null;
  selected?: boolean;
  badge?: number;
  onPress: () => void;
}) {
  return (
    <Pressable
      accessibilityRole="radio"
      accessibilityState={{ selected: !!selected }}
      onPress={onPress}
      style={({ pressed }) => [styles.choice, selected && styles.choiceSelected, pressed && { opacity: 0.9 }]}>
      <View style={styles.initial}>
        <Text style={[type.h3, { color: colors.textOnBrand }]}>{title.trim().charAt(0).toUpperCase()}</Text>
      </View>
      <View style={{ flex: 1 }}>
        <Text style={[type.body, { color: colors.textPrimary, fontWeight: '600' }]} numberOfLines={1}>
          {title}
        </Text>
        {subtitle ? <Text style={[type.caption, { color: colors.textSecondary }]}>{subtitle}</Text> : null}
      </View>
      {!!badge && (
        <View style={styles.badge}>
          <Text style={[type.caption, { color: colors.textOnBrand, fontWeight: '700' }]}>{badge}</Text>
        </View>
      )}
      {selected && <Ionicons name="checkmark-circle" size={24} color={colors.brandPrimary} />}
    </Pressable>
  );
}

const styles = StyleSheet.create({
  banner: {
    flexDirection: 'row',
    gap: spacing.md,
    padding: spacing.md + 2,
    borderRadius: radius.lg,
  },
  choice: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    padding: spacing.md,
    minHeight: minTouch + 12,
    borderWidth: 1.5,
    borderColor: colors.border,
    borderRadius: radius.lg,
    backgroundColor: colors.surfacePrimary,
  },
  choiceSelected: { borderColor: colors.brandPrimary, borderWidth: 2 },
  initial: {
    width: 44,
    height: 44,
    borderRadius: radius.md,
    backgroundColor: colors.brandPrimary,
    alignItems: 'center',
    justifyContent: 'center',
  },
  badge: {
    minWidth: 22,
    height: 22,
    borderRadius: 11,
    backgroundColor: colors.brandSecondary,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 6,
  },
});
