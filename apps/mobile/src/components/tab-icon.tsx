import Ionicons from '@expo/vector-icons/Ionicons';
import type { ComponentProps } from 'react';
import { View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { colors } from '@/theme/tokens';

type IconName = ComponentProps<typeof Ionicons>['name'];

/**
 * Bottom-tab icon: outline when idle; on the active tab, a filled icon on a soft orange pill
 * (Material 3 style), so the current tab is obvious without colour alone.
 */
export function tabIcon(name: IconName, active: IconName, dot?: () => boolean) {
  return function TabIcon({ focused }: { focused: boolean; color: unknown; size: number }) {
    const showDot = dot?.() ?? false;
    return (
      <View
        style={{
          width: 56,
          height: 30,
          borderRadius: 15,
          alignItems: 'center',
          justifyContent: 'center',
          backgroundColor: focused ? colors.accentSoft : 'transparent',
        }}>
        <Ionicons name={focused ? active : name} size={22} color={focused ? colors.accentText : colors.textSecondary} />
        {showDot && (
          <View
            style={{ position: 'absolute', top: 3, right: 14, width: 8, height: 8, borderRadius: 4, backgroundColor: colors.brandSecondary }}
          />
        )}
      </View>
    );
  };
}

/**
 * Shared bottom-bar styling for the customer and staff tabs. The bar is a little taller than
 * the default so the pill indicator and label fit; Android's navigation-button inset is
 * added on top, so the tabs never sit under the system buttons.
 */
export function useTabBarOptions() {
  const { bottom } = useSafeAreaInsets();
  return {
    tabBarActiveTintColor: colors.textPrimary,
    tabBarInactiveTintColor: colors.textSecondary,
    tabBarLabelStyle: { fontSize: 12, fontWeight: '600' as const },
    tabBarStyle: {
      backgroundColor: colors.surfacePrimary,
      borderTopColor: colors.border,
      height: 66 + bottom,
      paddingTop: 8,
      paddingBottom: bottom + 8,
    },
  };
}
