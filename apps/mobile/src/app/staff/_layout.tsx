import { Tabs } from 'expo-router/js-tabs';

import { BusinessTitle } from '@/components/business';
import { tabIcon, useTabBarOptions } from '@/components/tab-icon';
import { headerOptions } from '@/theme/tokens';

const StaffTitle = () => <BusinessTitle staff />;

/**
 * Staff bottom navigation: Home | Enquiries | Orders | Chat | More. Five tabs at most;
 * Catalog, customers, team and settings live under More.
 */
export default function StaffTabsLayout() {
  const tabBarOptions = useTabBarOptions();
  return (
    <Tabs screenOptions={{ ...headerOptions, ...tabBarOptions, headerTitleAlign: 'left' }}>
      <Tabs.Screen name="index" options={{ title: 'Home', headerTitle: StaffTitle, tabBarIcon: tabIcon('home-outline', 'home') }} />
      <Tabs.Screen name="orders" options={{ title: 'Enquiries', tabBarIcon: tabIcon('mail-unread-outline', 'mail-unread') }} />
      <Tabs.Screen name="order-list" options={{ title: 'Orders', tabBarIcon: tabIcon('receipt-outline', 'receipt') }} />
      <Tabs.Screen name="chat" options={{ title: 'Chat', tabBarIcon: tabIcon('chatbubbles-outline', 'chatbubbles') }} />
      <Tabs.Screen name="settings" options={{ title: 'More', tabBarIcon: tabIcon('ellipsis-horizontal-circle-outline', 'ellipsis-horizontal-circle') }} />
    </Tabs>
  );
}
