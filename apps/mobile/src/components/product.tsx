import Ionicons from '@expo/vector-icons/Ionicons';
import { Image } from 'expo-image';
import { router } from 'expo-router';
import { Pressable, StyleSheet, Text, View, type ViewStyle } from 'react-native';

import { STATUS_LABEL, type Product, type ProductStatus } from '@/data/catalogue';
import { formatINR } from '@/lib/format';
import { colors, radius, spacing, type } from '@/theme/tokens';

/** The product's first photo, or a soft grey panel with an image icon when it has none. */
export function ProductThumb({ product, label, height = 120 }: { product: Product; label: string; height?: number }) {
  const hero = product.images[0];
  if (hero) {
    return (
      <Image
        source={{ uri: hero.url }}
        alt={hero.alt || product.name}
        style={[styles.thumb, { height }]}
        contentFit="cover"
        transition={150}
        cachePolicy="disk"
      />
    );
  }
  return (
    <View style={[styles.thumb, styles.placeholder, { height }]} accessibilityLabel={label || undefined}>
      <Ionicons name="image-outline" size={Math.min(36, height / 3)} color="#9AA4B2" />
    </View>
  );
}

const BADGE: Record<ProductStatus, { bg: string; fg: string }> = {
  published: { bg: colors.successSoft, fg: colors.success },
  temporarily_unavailable: { bg: colors.warningSoft, fg: colors.warning },
  draft: { bg: colors.surfaceSunken, fg: colors.textSecondary },
  archived: { bg: colors.errorSoft, fg: colors.error },
};

export function StatusBadge({ status }: { status: ProductStatus }) {
  const c = BADGE[status];
  return (
    <View style={[styles.badge, { backgroundColor: c.bg }]}>
      <Text style={[styles.badgeText, { color: c.fg }]}>{STATUS_LABEL[status]}</Text>
    </View>
  );
}

/** One line: "₹2,200 + Tax", "From ₹4,500 + Tax" or "Price on quotation". */
export function PriceLine({ product, compact }: { product: Product; compact?: boolean }) {
  const t = compact ? type.label : type.body;
  if (product.listedPrice == null || product.pricingType === 'quote') {
    return <Text style={[t, { color: colors.textSecondary, fontWeight: '400' }]}>Price on quotation</Text>;
  }
  return (
    <Text style={[t, { color: colors.textPrimary, fontWeight: '600' }]}>
      {product.pricingType === 'starting_from' ? 'From ' : ''}
      {formatINR(product.listedPrice)}
      <Text style={{ color: colors.textSecondary, fontWeight: '400' }}>
        {product.taxNote ? ` ${product.taxNote}` : ''}
        {product.unit && product.unit !== 'piece' ? ` per ${product.unit}` : ''}
      </Text>
    </Text>
  );
}

/** Catalogue tile: photo on top, name and price under it. Two of these sit side by side. */
export function ProductCard({ product, categoryName, style }: { product: Product; categoryName: string; style?: ViewStyle }) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={`${product.name}, ${categoryName}`}
      onPress={() => router.push({ pathname: '/product/[id]', params: { id: product.id } })}
      style={({ pressed }) => [styles.card, style, pressed && { opacity: 0.85 }]}>
      <ProductThumb product={product} label={categoryName} height={116} />
      <View style={{ padding: spacing.md, paddingTop: spacing.sm + 2, gap: 2 }}>
        <Text style={[type.body, { color: colors.textPrimary, fontWeight: '600', lineHeight: 21 }]} numberOfLines={2}>
          {product.name}
        </Text>
        <PriceLine product={product} compact />
        {product.status === 'temporarily_unavailable' && <StatusBadge status={product.status} />}
      </View>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  thumb: { width: '100%', backgroundColor: '#EEF1F5' },
  placeholder: { alignItems: 'center', justifyContent: 'center' },
  badge: { alignSelf: 'flex-start', paddingHorizontal: 10, paddingVertical: 3, borderRadius: radius.pill },
  badgeText: { ...type.caption, fontWeight: '600' },
  card: {
    backgroundColor: colors.surfacePrimary,
    borderRadius: radius.lg,
    borderWidth: 1,
    borderColor: colors.border,
    overflow: 'hidden',
  },
});
