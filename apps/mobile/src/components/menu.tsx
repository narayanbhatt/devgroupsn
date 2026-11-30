import Ionicons from '@expo/vector-icons/Ionicons';
import { router, type Href } from 'expo-router';
import type { ReactNode } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { colors, minTouch, radius, spacing, type } from '@/theme/tokens';

/** A white card holding menu rows. */
export function MenuGroup({ children, style }: { children: ReactNode; style?: object }) {
  return <View style={[styles.group, style]}>{children}</View>;
}

/** One tappable row in a settings-style menu. */
export function MenuRow({
  icon,
  label,
  hint,
  badge,
  href,
  onPress,
  danger,
  last,
}: {
  icon: React.ComponentProps<typeof Ionicons>['name'];
  label: string;
  hint?: string;
  badge?: number;
  href?: Href;
  onPress?: () => void;
  danger?: boolean;
  last?: boolean;
}) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={badge ? `${label}, ${badge} waiting` : label}
      onPress={onPress ?? (() => href && router.push(href))}
      style={({ pressed }) => [styles.row, !last && styles.rowDivider, pressed && { backgroundColor: colors.surfaceSecondary }]}>
      <Ionicons name={icon} size={20} color={danger ? colors.error : colors.brandPrimary} />
      <View style={{ flex: 1, paddingVertical: spacing.sm }}>
        <Text style={[type.body, { color: danger ? colors.error : colors.textPrimary }]}>{label}</Text>
        {hint && <Text style={[type.caption, { color: colors.textSecondary }]}>{hint}</Text>}
      </View>
      {!!badge && (
        <View style={styles.badge}>
          <Text style={[type.caption, { color: colors.textOnBrand, fontWeight: '700' }]}>{badge}</Text>
        </View>
      )}
      {!danger && <Ionicons name="chevron-forward" size={18} color={colors.textSecondary} />}
    </Pressable>
  );
}

const styles = StyleSheet.create({
  group: {
    backgroundColor: colors.surfacePrimary,
    borderRadius: radius.lg,
    borderWidth: 1,
    borderColor: colors.border,
    overflow: 'hidden',
  },
  row: {
    minHeight: minTouch + 8,
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    paddingHorizontal: spacing.lg,
  },
  rowDivider: { borderBottomWidth: 1, borderBottomColor: colors.border },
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
