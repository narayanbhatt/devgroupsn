import Ionicons from '@expo/vector-icons/Ionicons';
import { router } from 'expo-router';
import type { ComponentProps } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { LinkButton } from '@/components/form';
import { colors, radius, spacing, type } from '@/theme/tokens';

/**
 * C01 Welcome: the signed-out landing screen. People pick why they're here first, so
 * buyers and sellers each get the next steps that fit them after sign-up.
 */
export default function WelcomeScreen() {
  return (
    <SafeAreaView style={styles.root}>
      <View style={styles.brandRow}>
        <View style={styles.mark}>
          <Text style={styles.markText}>D</Text>
        </View>
        <Text style={styles.brand}>Digitell</Text>
      </View>

      <View style={{ gap: spacing.sm, marginTop: spacing.xxl + spacing.sm }}>
        <Text style={styles.title} accessibilityRole="header">
          Your shops, in your pocket.
        </Text>
        <Text style={[type.body, { color: colors.textSecondary }]}>
          See the catalogue, ask for a price, track your order and chat with the shop. All in one place.
        </Text>
      </View>

      <Text style={[type.label, { color: colors.textSecondary, marginTop: spacing.xxl, marginBottom: spacing.md }]}>
        How will you use Digitell?
      </Text>
      <View style={{ gap: spacing.md }}>
        <PathCard
          icon="cart-outline"
          title="I buy from a shop"
          hint="A shop invited me or gave me a code"
          onPress={() => router.push({ pathname: '/register', params: { intent: 'buy' } })}
          primary
        />
        <PathCard
          icon="storefront-outline"
          title="I run a shop or business"
          hint="Put my catalogue online and get enquiries"
          onPress={() => router.push({ pathname: '/register', params: { intent: 'sell' } })}
        />
      </View>

      <View style={{ flex: 1 }} />
      <LinkButton label="I already have an account. Sign in" onPress={() => router.push('/sign-in')} />
    </SafeAreaView>
  );
}

function PathCard({
  icon,
  title,
  hint,
  onPress,
  primary,
}: {
  icon: ComponentProps<typeof Ionicons>['name'];
  title: string;
  hint: string;
  onPress: () => void;
  primary?: boolean;
}) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityHint={hint}
      onPress={onPress}
      style={({ pressed }) => [styles.card, primary && styles.cardPrimary, pressed && { backgroundColor: colors.surfaceSecondary }]}>
      <View style={[styles.cardIcon, { backgroundColor: primary ? colors.accentSoft : colors.surfaceSunken }]}>
        <Ionicons name={icon} size={26} color={primary ? colors.accentText : colors.textPrimary} />
      </View>
      <View style={{ flex: 1, gap: 2 }}>
        <Text style={[type.body, { fontSize: 17, color: colors.textPrimary, fontWeight: '600' }]}>{title}</Text>
        <Text style={[type.label, { color: colors.textSecondary, fontWeight: '400' }]}>{hint}</Text>
      </View>
      <Ionicons name="chevron-forward" size={20} color={colors.textPrimary} />
    </Pressable>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: colors.surfacePrimary, paddingHorizontal: spacing.xl - 4, paddingTop: spacing.xxl, paddingBottom: spacing.lg },
  brandRow: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  mark: { width: 40, height: 40, borderRadius: radius.md, backgroundColor: colors.brandPrimary, alignItems: 'center', justifyContent: 'center' },
  markText: { ...type.h3, fontWeight: '700', color: colors.textOnBrand },
  brand: { ...type.h3, fontWeight: '700', color: colors.textPrimary, letterSpacing: 0.5 },
  title: { fontSize: 30, lineHeight: 38, fontWeight: '700', color: colors.textPrimary },
  card: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.lg,
    padding: 18,
    borderRadius: radius.lg,
    borderWidth: 1.5,
    borderColor: colors.border,
    backgroundColor: colors.surfacePrimary,
  },
  cardPrimary: { borderColor: colors.brandPrimary, borderWidth: 2 },
  cardIcon: { width: 48, height: 48, borderRadius: 14, alignItems: 'center', justifyContent: 'center' },
});
