import { router } from 'expo-router';
import { ScrollView } from 'react-native';

import { BusinessChoice } from '@/components/business';
import { LinkButton } from '@/components/form';
import { SectionTitle } from '@/components/ui';
import { useAuth } from '@/lib/auth';
import { colors, spacing } from '@/theme/tokens';

/** Pick the shop to buy from, or the business to work for. */
export default function SwitchScreen() {
  const { shops, shop, chooseShop, workplaces, workplace, chooseWorkplace, staffView, setStaffView } = useAuth();

  return (
    <ScrollView style={{ flex: 1, backgroundColor: colors.surfaceSecondary }} contentContainerStyle={{ padding: spacing.lg, gap: spacing.sm }}>
      {shops.length > 0 && <SectionTitle>Shops you buy from</SectionTitle>}
      {shops.map((s) => (
        <BusinessChoice
          key={s.key}
          title={s.name}
          subtitle={s.asBusinessName ? `Buying for ${s.asBusinessName}` : 'Buying for yourself'}
          badge={s.unreadChats}
          selected={!staffView && s.key === shop?.key}
          onPress={() => {
            chooseShop(s.key);
            setStaffView(false);
            router.back();
          }}
        />
      ))}
      {workplaces.length > 0 && <SectionTitle>Businesses you work for</SectionTitle>}
      {workplaces.map((w) => (
        <BusinessChoice
          key={w.businessId}
          title={w.name}
          subtitle={w.isOwner ? 'Owner' : 'Staff'}
          badge={w.unreadChats + w.pendingJoinRequests}
          selected={staffView && w.businessId === workplace?.businessId}
          onPress={() => {
            chooseWorkplace(w.businessId);
            setStaffView(true);
            router.back();
          }}
        />
      ))}
      <LinkButton label="Join a shop with a code" onPress={() => router.replace('/connect')} />
      <LinkButton label="Register your business" onPress={() => router.replace('/business-register')} />
    </ScrollView>
  );
}
