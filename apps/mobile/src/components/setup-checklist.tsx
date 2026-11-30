import Ionicons from '@expo/vector-icons/Ionicons';
import { router, useFocusEffect, type Href } from 'expo-router';
import { useCallback, useState } from 'react';
import { Pressable, Share, StyleSheet, Text, View } from 'react-native';

import { fetchAllProducts } from '@/data/catalogue';
import { createInviteLink, formatCode, listCustomers, listInviteLinks } from '@/data/business';
import { hasRole, useAuth } from '@/lib/auth';
import { isSupabaseConfigured } from '@/lib/supabase';
import { colors, minTouch, radius, spacing, type } from '@/theme/tokens';

interface Progress {
  products: number;
  customers: number;
  code: string | null;
}

/**
 * "Get your shop ready": the first things a new business does, ticked off as they happen.
 * Shown to the business's admins until every step is done, then it disappears.
 */
export function SetupChecklist() {
  const { workplace, staffRoles } = useAuth();
  const businessId = workplace?.businessId;
  const isAdmin = hasRole(staffRoles, 'admin');
  const [p, setP] = useState<Progress | null>(null);

  useFocusEffect(
    useCallback(() => {
      if (!isSupabaseConfigured || !businessId || !isAdmin) return;
      let cancelled = false;
      Promise.all([fetchAllProducts(), listCustomers(businessId, '', 'active'), listInviteLinks(businessId)])
        .then(([products, customers, links]) => {
          if (!cancelled) setP({ products: products.length, customers: customers.length, code: links[0]?.code ?? null });
        })
        .catch(() => undefined);
      return () => {
        cancelled = true;
      };
    }, [businessId, isAdmin]),
  );

  if (!p || !businessId) return null;
  const steps = [true, p.products > 0, p.customers > 0, p.code != null];
  const done = steps.filter(Boolean).length;
  if (done === steps.length) return null;

  async function shareCode() {
    let code = p!.code;
    if (!code) {
      try {
        code = await createInviteLink(businessId!, 'Shop code');
        setP((x) => (x ? { ...x, code } : x));
      } catch {
        router.push('/staff-customers');
        return;
      }
    }
    await Share.share({
      message: `Join ${workplace?.name ?? 'our shop'} on Digitell to see our catalogue and order. Install the Digitell app and enter the code ${formatCode(code)}.`,
    });
  }

  return (
    <View style={styles.card}>
      <View style={styles.head}>
        <Text style={[type.h3, { color: colors.textPrimary, fontWeight: '700' }]}>Get your shop ready</Text>
        <Text style={[type.label, { color: colors.textSecondary, fontWeight: '400' }]}>
          {done} of {steps.length}
        </Text>
      </View>
      <View style={styles.track} accessibilityLabel={`${done} of ${steps.length} steps done`}>
        <View style={[styles.fill, { width: `${(done / steps.length) * 100}%` }]} />
      </View>
      <Step n={1} done title="Register your business" />
      <Step
        n={2}
        done={steps[1]}
        title="Add your first product"
        hint="A photo, a name and a price. About a minute."
        href={{ pathname: '/staff-product/[id]', params: { id: 'new' } }}
      />
      <Step n={3} done={steps[2]} title="Invite your customers" hint="By mobile number" href="/staff-customers" />
      <Step
        n={4}
        done={steps[3]}
        title="Share your shop code"
        hint={p.code ? `Your code is ${formatCode(p.code)}` : 'Customers type it in the app to join'}
        onPress={shareCode}
        action="Share"
        last
      />
    </View>
  );
}

function Step({
  n,
  done,
  title,
  hint,
  href,
  onPress,
  action,
  last,
}: {
  n: number;
  done?: boolean;
  title: string;
  hint?: string;
  href?: Href;
  onPress?: () => void;
  action?: string;
  last?: boolean;
}) {
  const content = (
    <>
      <View style={[styles.dot, done && styles.dotDone]}>
        {done ? (
          <Ionicons name="checkmark" size={16} color={colors.textOnBrand} />
        ) : (
          <Text style={[type.caption, { fontWeight: '600', color: colors.textPrimary }]}>{n}</Text>
        )}
      </View>
      <View style={{ flex: 1 }}>
        <Text
          style={[
            type.body,
            done ? { color: colors.textSecondary, textDecorationLine: 'line-through' } : { color: colors.textPrimary, fontWeight: '600' },
          ]}>
          {title}
        </Text>
        {!done && hint ? <Text style={[type.caption, { color: colors.textSecondary }]}>{hint}</Text> : null}
      </View>
      {!done &&
        (action ? (
          <View style={styles.action}>
            <Text style={[type.label, { color: colors.textOnBrand }]}>{action}</Text>
          </View>
        ) : (
          <Ionicons name="chevron-forward" size={20} color={colors.textPrimary} />
        ))}
    </>
  );
  if (done) return <View style={[styles.row, !last && styles.divider]}>{content}</View>;
  return (
    <Pressable
      accessibilityRole="button"
      onPress={onPress ?? (() => href && router.push(href))}
      style={({ pressed }) => [styles.row, !last && styles.divider, pressed && { opacity: 0.7 }]}>
      {content}
    </Pressable>
  );
}

const styles = StyleSheet.create({
  card: {
    backgroundColor: colors.surfacePrimary,
    borderRadius: radius.lg,
    borderWidth: 1,
    borderColor: colors.border,
    paddingHorizontal: spacing.lg,
    paddingTop: spacing.lg,
  },
  head: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'baseline' },
  track: { height: 6, borderRadius: 3, backgroundColor: colors.surfaceSunken, marginTop: spacing.md, marginBottom: spacing.xs },
  fill: { height: 6, borderRadius: 3, backgroundColor: colors.brandSecondary },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, minHeight: minTouch + 12, paddingVertical: spacing.sm },
  divider: { borderBottomWidth: 1, borderBottomColor: colors.border },
  dot: {
    width: 28,
    height: 28,
    borderRadius: 14,
    borderWidth: 2,
    borderColor: colors.borderStrong,
    alignItems: 'center',
    justifyContent: 'center',
  },
  dotDone: { backgroundColor: colors.success, borderColor: colors.success },
  action: { paddingHorizontal: 14, paddingVertical: spacing.sm, borderRadius: radius.sm, backgroundColor: colors.brandPrimary },
});
