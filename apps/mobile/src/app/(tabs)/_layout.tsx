import Ionicons from '@expo/vector-icons/Ionicons';
import { Tabs } from 'expo-router/js-tabs';
import { router } from 'expo-router';
import { Pressable, Text, View } from 'react-native';

import { BusinessTitle } from '@/components/business';
import { SwipeTabs } from '@/components/swipe-tabs';
import { tabIcon, useTabBarOptions } from '@/components/tab-icon';
import { useBasket } from '@/lib/basket';

import { colors, headerOptions, type as typo } from '@/theme/tokens';

/** Header button to the enquiry basket, with how many products are in it. */
function BasketButton() {
  const { count } = useBasket();
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={`Your enquiry, ${count} product${count === 1 ? '' : 's'}`}
      onPress={() => router.push('/enquiry')}
      hitSlop={8}
      style={{ width: 48, height: 48, marginRight: 4, alignItems: 'center', justifyContent: 'center' }}>
      <Ionicons name="clipboard-outline" size={24} color={colors.textPrimary} />
      {count > 0 && (
        <View
          style={{
            position: 'absolute',
            right: 6,
            top: 6,
            minWidth: 18,
            height: 18,
            borderRadius: 9,
            backgroundColor: colors.brandSecondary,
            alignItems: 'center',
            justifyContent: 'center',
            paddingHorizontal: 4,
          }}>
          <Text style={[typo.caption, { fontSize: 11, color: colors.textOnBrand, fontWeight: '700', lineHeight: 14 }]}>{count}</Text>
        </View>
      )}
    </Pressable>
  );
}

const ShopTitle = () => <BusinessTitle />;

/** Customer bottom navigation: Home | Orders | Chat | Account. Swipe sideways to move between them. */
export default function TabsLayout() {
  const tabBarOptions = useTabBarOptions();
  return (
    <Tabs
      screenLayout={({ route, children }) => <SwipeTabs route={route.name}>{children}</SwipeTabs>}
      screenOptions={{ ...headerOptions, ...tabBarOptions, headerTitleAlign: 'left' }}>
      <Tabs.Screen
        name="index"
        options={{ title: 'Home', headerTitle: ShopTitle, tabBarIcon: tabIcon('home-outline', 'home'), headerRight: BasketButton }}
      />
      <Tabs.Screen name="orders" options={{ title: 'Orders', tabBarIcon: tabIcon('receipt-outline', 'receipt') }} />
      <Tabs.Screen name="chat" options={{ title: 'Chat', tabBarIcon: tabIcon('chatbubbles-outline', 'chatbubbles') }} />
      <Tabs.Screen name="profile" options={{ title: 'Account', tabBarIcon: tabIcon('person-outline', 'person') }} />
    </Tabs>
  );
}
