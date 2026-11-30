import { ScrollView } from 'react-native';

import { BusinessStatusBanner } from '@/components/business';
import { MenuGroup, MenuRow as Row } from '@/components/menu';
import { Body, H1, SectionTitle } from '@/components/ui';
import { hasRole, ROLE_LABEL, useAuth } from '@/lib/auth';
import { colors, spacing } from '@/theme/tokens';

/** Staff "More" tab: catalog, the business, its customers and team, and switching views (A17). */
export default function StaffSettingsScreen() {
  const { profile, workplace, workplaces, shops, staffRoles, setStaffView, signOut } = useAuth();
  const canInvite = hasRole(staffRoles, 'order_manager') || hasRole(staffRoles, 'support_agent');
  const isAdmin = hasRole(staffRoles, 'admin');

  return (
    <ScrollView style={{ flex: 1, backgroundColor: colors.surfaceSecondary }} contentContainerStyle={{ padding: spacing.lg, gap: spacing.sm }}>
      <H1>{workplace?.name ?? 'Your business'}</H1>
      <Body muted>
        {profile?.full_name || profile?.email} · {workplace?.isOwner ? 'Owner' : staffRoles.map((r) => ROLE_LABEL[r]).join(', ')}
      </Body>
      <BusinessStatusBanner />

      <SectionTitle>Shop</SectionTitle>
      <MenuGroup>
        <Row icon="grid-outline" label="Catalog" hint="Products, prices and photos" href="/staff-catalog" />
        <Row icon="pricetags-outline" label="Categories" hint="Group products for customers" href="/staff-categories" last />
      </MenuGroup>

      <SectionTitle>People</SectionTitle>
      <MenuGroup>
        <Row
          icon="people-outline"
          label="Customers"
          hint={canInvite ? 'Invite, approve and manage customers' : 'See your customers'}
          badge={workplace?.pendingJoinRequests}
          href="/staff-customers"
          last={!isAdmin}
        />
        {isAdmin && <Row icon="id-card-outline" label="Team" hint="Invite staff and choose what each can do" href="/staff-team" last />}
      </MenuGroup>

      <SectionTitle>Switch</SectionTitle>
      <MenuGroup>
        {(workplaces.length > 1 || shops.length > 0) && (
          <Row icon="swap-horizontal-outline" label="Switch business" href="/switch" />
        )}
        {shops.length > 0 && <Row icon="storefront-outline" label="Shop as a customer" onPress={() => setStaffView(false)} />}
        <Row icon="add-circle-outline" label="Register another business" href="/business-register" last />
      </MenuGroup>

      <MenuGroup style={{ marginTop: spacing.xl }}>
        <Row icon="log-out-outline" label="Sign out" onPress={signOut} danger last />
      </MenuGroup>
    </ScrollView>
  );
}
