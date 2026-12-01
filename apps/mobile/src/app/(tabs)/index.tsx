import Ionicons from '@expo/vector-icons/Ionicons';
import { router, useFocusEffect } from 'expo-router';
import { useCallback, useMemo, useState } from 'react';
import { FlatList, Pressable, RefreshControl, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';

import { ProductCard } from '@/components/product';
import { EmptyState, ErrorState, LoadingState } from '@/components/ui';
import { fetchCatalogue, type Category } from '@/data/catalogue';
import { fetchMyEnquiries, type EnquirySummary } from '@/data/enquiries';
import { useAuth } from '@/lib/auth';
import { useBasket } from '@/lib/basket';
import { isSupabaseConfigured } from '@/lib/supabase';
import { useAsync } from '@/lib/use-async';
import { colors, minTouch, radius, spacing, type } from '@/theme/tokens';

/**
 * Home: the shop's catalogue (C03), with anything waiting on the customer pinned on top
 * and the unsent enquiry as a bar above the tabs, like a shopping cart.
 */
export default function HomeScreen() {
  const { shop, profile } = useAuth();
  const { count } = useBasket();
  // A different shop (or buying for a different business) is a different catalogue.
  const { state, retry } = useAsync(fetchCatalogue, shop?.businessId ?? '');
  const [query, setQuery] = useState('');
  const [category, setCategory] = useState<string | null>(null);
  const quoted = useQuotedEnquiries(profile?.id, shop?.key);

  const visible = useMemo(() => {
    if (state.status !== 'success') return [];
    const q = query.trim().toLowerCase();
    return state.data.products.filter(
      (p) =>
        (!category || p.categoryId === category) &&
        (!q || p.name.toLowerCase().includes(q) || p.sku.toLowerCase().includes(q) || p.description.toLowerCase().includes(q)),
    );
  }, [state, query, category]);

  if (state.status === 'loading') return <LoadingState />;
  if (state.status === 'error') return <ErrorState message={state.message} onRetry={retry} />;

  const catName = (id: string) => state.data.categories.find((c) => c.id === id)?.name ?? '';
  const offline = state.data.offlineSince;

  return (
    <View style={styles.root}>
      <View style={styles.header}>
        <View style={styles.search}>
          <Ionicons name="search" size={20} color={colors.textSecondary} />
          <TextInput
            value={query}
            onChangeText={setQuery}
            placeholder="Search products"
            placeholderTextColor={colors.textSecondary}
            style={styles.searchInput}
            accessibilityLabel="Search products"
            returnKeyType="search"
          />
          {query ? (
            <Pressable accessibilityRole="button" accessibilityLabel="Clear search" onPress={() => setQuery('')} hitSlop={8}>
              <Ionicons name="close-circle" size={20} color={colors.textSecondary} />
            </Pressable>
          ) : null}
        </View>
      </View>
      {offline && (
        <View style={styles.offline} accessibilityRole="alert">
          <Text style={styles.offlineText}>
            You’re offline. Showing the catalogue saved on {new Date(offline).toLocaleDateString('en-IN')}.
          </Text>
        </View>
      )}
      <FlatList
        data={visible}
        keyExtractor={(p) => p.id}
        numColumns={2}
        columnWrapperStyle={{ gap: spacing.md }}
        contentContainerStyle={{ padding: spacing.lg, gap: spacing.md, flexGrow: 1, paddingBottom: count > 0 ? 88 : spacing.lg }}
        ListHeaderComponent={
          <View style={{ gap: spacing.md }}>
            {!isSupabaseConfigured && (
              <View style={styles.notice}>
                <Text style={[type.caption, { color: colors.info }]}>Demo mode: showing sample catalogue data.</Text>
              </View>
            )}
            {quoted.length > 0 && <QuotationReady items={quoted} />}
            <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={{ gap: spacing.sm }}>
              <Chip label="All" selected={category === null} onPress={() => setCategory(null)} />
              {state.data.categories.map((c: Category) => (
                <Chip key={c.id} label={c.name} selected={category === c.id} onPress={() => setCategory(c.id)} />
              ))}
            </ScrollView>
          </View>
        }
        ListEmptyComponent={<EmptyState title="No products found" hint="Try another search or category." />}
        renderItem={({ item }) => <ProductCard product={item} categoryName={catName(item.categoryId)} style={{ flex: 1, maxWidth: '50%' }} />}
        refreshControl={<RefreshControl refreshing={false} onRefresh={retry} colors={[colors.brandPrimary]} />}
      />
      {count > 0 && (
        <Pressable
          accessibilityRole="button"
          onPress={() => router.push('/enquiry')}
          style={({ pressed }) => [styles.basketBar, pressed && { opacity: 0.9 }]}>
          <Text style={styles.basketText}>
            {count} product{count === 1 ? '' : 's'} in your enquiry
          </Text>
          <Text style={styles.basketText}>Review</Text>
        </Pressable>
      )}
    </View>
  );
}

/** Enquiries whose quotation is waiting for the customer's answer. */
function useQuotedEnquiries(userId: string | undefined, shopKey: string | undefined) {
  const [list, setList] = useState<EnquirySummary[]>([]);
  useFocusEffect(
    useCallback(() => {
      if (!isSupabaseConfigured || !userId) return;
      let cancelled = false;
      fetchMyEnquiries(userId)
        .then((l) => !cancelled && setList(l.filter((e) => e.status === 'quoted')))
        .catch(() => undefined);
      return () => {
        cancelled = true;
      };
      // The shop is read inside the fetch; reload when it changes.
      // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [userId, shopKey]),
  );
  return list;
}

function QuotationReady({ items }: { items: EnquirySummary[] }) {
  const one = items.length === 1 ? items[0] : null;
  return (
    <Pressable
      accessibilityRole="button"
      onPress={() => (one ? router.push({ pathname: '/enquiries/[id]', params: { id: one.id } }) : router.navigate('/orders'))}
      style={({ pressed }) => [styles.ready, pressed && { opacity: 0.9 }]}>
      <View style={styles.readyIcon}>
        <Ionicons name="document-text-outline" size={22} color={colors.textOnBrand} />
      </View>
      <View style={{ flex: 1 }}>
        <Text style={[type.body, { color: colors.textOnBrand, fontWeight: '600' }]}>
          {one ? 'Your quotation is ready' : `${items.length} quotations are ready`}
        </Text>
        <Text style={[type.caption, { color: '#C9D3E3' }]}>{one ? one.number : 'Review and approve them'}</Text>
      </View>
      <Text style={[type.body, { color: colors.textOnBrand, fontWeight: '600' }]}>Review</Text>
    </Pressable>
  );
}

function Chip({ label, selected, onPress }: { label: string; selected: boolean; onPress: () => void }) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ selected }}
      onPress={onPress}
      style={[styles.chip, selected && styles.chipSelected]}>
      <Text style={[styles.chipLabel, selected && { color: colors.textOnBrand }]}>{label}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: colors.surfaceSecondary },
  header: { paddingHorizontal: spacing.lg, paddingBottom: spacing.md, backgroundColor: colors.surfacePrimary },
  search: {
    minHeight: minTouch,
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    borderRadius: radius.md,
    paddingHorizontal: 14,
    backgroundColor: colors.surfaceSunken,
  },
  searchInput: { flex: 1, minHeight: minTouch, color: colors.textPrimary, ...type.body },
  chip: {
    minHeight: 38,
    paddingHorizontal: spacing.lg,
    borderRadius: 19,
    borderWidth: 1.5,
    borderColor: colors.borderStrong,
    backgroundColor: colors.surfacePrimary,
    justifyContent: 'center',
  },
  chipSelected: { backgroundColor: colors.brandPrimary, borderColor: colors.brandPrimary },
  chipLabel: { ...type.label, fontWeight: '500', color: colors.textPrimary },
  ready: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    padding: 14,
    borderRadius: radius.lg,
    backgroundColor: colors.brandPrimary,
  },
  readyIcon: {
    width: 40,
    height: 40,
    borderRadius: radius.md,
    backgroundColor: colors.brandSecondary,
    alignItems: 'center',
    justifyContent: 'center',
  },
  notice: { padding: spacing.md, borderRadius: radius.md, backgroundColor: colors.infoSoft },
  offline: { backgroundColor: colors.warningSoft, paddingHorizontal: spacing.lg, paddingVertical: spacing.sm },
  offlineText: { ...type.caption, color: colors.warning, fontWeight: '600' },
  basketBar: {
    position: 'absolute',
    left: spacing.lg,
    right: spacing.lg,
    bottom: spacing.md,
    minHeight: 56,
    borderRadius: 14,
    paddingHorizontal: spacing.lg,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    // The darker orange keeps white text readable (4.5:1); the bright one is for badges only.
    backgroundColor: colors.accentText,
  },
  basketText: { ...type.body, color: colors.textOnBrand, fontWeight: '600' },
});
