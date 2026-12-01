import { Stack } from 'expo-router';
import { StatusBar } from 'expo-status-bar';
import { ActivityIndicator, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { AuthProvider, useAuth } from '@/lib/auth';
import { BasketProvider } from '@/lib/basket';
import { isSupabaseConfigured } from '@/lib/supabase';
import { colors, headerOptions, spacing, type } from '@/theme/tokens';

const TABS_CONTENT = { backgroundColor: colors.surfaceSecondary, paddingBottom: 0 };

export default function RootLayout() {
  return (
    <AuthProvider>
      <BasketProvider>
        <StatusBar style="dark" />
        <RootNavigator />
      </BasketProvider>
    </AuthProvider>
  );
}

function RootNavigator() {
  const { initializing, session, recoveryPending, isStaff, staffView, shops, workplaces } = useAuth();
  // The app draws edge to edge on Android, so keep every pushed screen's content above the
  // on-screen navigation buttons. The tab groups already sit above them via their tab bar.
  const { bottom } = useSafeAreaInsets();

  if (initializing) return <Splash />;

  // Demo mode (no Supabase configured) skips sign-in and shows sample data.
  const signedIn = !isSupabaseConfigured || (session != null && !recoveryPending);
  // Nobody has onboarded them yet: show invites, the code box and business registration.
  const unlinked = isSupabaseConfigured && signedIn && shops.length === 0 && workplaces.length === 0;
  // Staff who don't buy anywhere only have the staff side.
  const showStaff = signedIn && !unlinked && isStaff && (staffView || shops.length === 0);

  return (
    <Stack
      screenOptions={{
        ...headerOptions,
        contentStyle: { backgroundColor: colors.surfaceSecondary, paddingBottom: bottom },
      }}>
      {/* Email links land here whether or not anyone is signed in yet. */}
      <Stack.Screen name="auth/callback" options={{ headerShown: false }} />
      <Stack.Protected guard={!signedIn}>
        <Stack.Screen name="(auth)" options={{ headerShown: false }} />
      </Stack.Protected>
      <Stack.Protected guard={unlinked}>
        <Stack.Screen name="(start)/index" options={{ title: '' }} />
      </Stack.Protected>
      <Stack.Protected guard={signedIn && !unlinked && !showStaff}>
        <Stack.Screen name="(tabs)" options={{ headerShown: false, contentStyle: TABS_CONTENT }} />
      </Stack.Protected>
      <Stack.Protected guard={showStaff}>
        <Stack.Screen name="staff" options={{ headerShown: false, contentStyle: TABS_CONTENT }} />
        <Stack.Screen name="staff-product/[id]" options={{ title: 'Product' }} />
        <Stack.Screen name="staff-catalog" options={{ title: 'Catalog' }} />
        <Stack.Screen name="staff-categories" options={{ title: 'Categories' }} />
        <Stack.Screen name="staff-enquiry/[id]" options={{ title: 'Enquiry' }} />
        <Stack.Screen name="staff-quotation/[id]" options={{ title: 'Quotation' }} />
        <Stack.Screen name="staff-order/[id]" options={{ title: 'Order' }} />
        <Stack.Screen name="staff-customers" options={{ title: 'Customers' }} />
        <Stack.Screen name="staff-team" options={{ title: 'Team' }} />
      </Stack.Protected>
      <Stack.Protected guard={signedIn}>
        <Stack.Screen name="connect" options={{ title: 'Join a shop' }} />
        <Stack.Screen name="business-register" options={{ title: '' }} />
        <Stack.Screen name="switch" options={{ title: 'Switch business', presentation: 'modal' }} />
        <Stack.Screen name="product/[id]" options={{ title: 'Product' }} />
        <Stack.Screen name="enquiry/index" options={{ title: 'Your enquiry' }} />
        <Stack.Screen name="enquiry/details" options={{ title: 'Enquiry details' }} />
        <Stack.Screen name="enquiries/[id]" options={{ title: 'Enquiry' }} />
        <Stack.Screen name="quotation/[id]" options={{ title: 'Quotation' }} />
        <Stack.Screen name="order/[id]" options={{ title: 'Order' }} />
        <Stack.Screen name="order-payment/[id]" options={{ title: 'Payment details' }} />
        <Stack.Screen name="profile/edit" options={{ title: 'Personal information' }} />
        <Stack.Screen name="profile/organization" options={{ title: 'Organization' }} />
        <Stack.Screen name="profile/addresses" options={{ title: 'Addresses' }} />
        <Stack.Screen name="conversation/[id]" options={{ title: 'Chat' }} />
      </Stack.Protected>
    </Stack>
  );
}

function Splash() {
  return (
    <View style={styles.splash}>
      <View style={styles.mark}>
        <Text style={styles.markText}>D</Text>
      </View>
      <Text style={styles.brand}>Digitell</Text>
      <ActivityIndicator color={colors.brandSecondary} style={{ marginTop: spacing.xl }} />
    </View>
  );
}

const styles = StyleSheet.create({
  splash: { flex: 1, backgroundColor: colors.surfacePrimary, alignItems: 'center', justifyContent: 'center', gap: spacing.md },
  mark: { width: 64, height: 64, borderRadius: 18, backgroundColor: colors.brandPrimary, alignItems: 'center', justifyContent: 'center' },
  markText: { ...type.h1, color: colors.textOnBrand },
  brand: { ...type.h2, color: colors.textPrimary, letterSpacing: 0.5 },
});
