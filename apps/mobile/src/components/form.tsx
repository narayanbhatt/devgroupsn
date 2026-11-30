import Ionicons from '@expo/vector-icons/Ionicons';
import { useRef, useState, type ReactNode } from 'react';
import {
  KeyboardAvoidingView,
  Platform,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
  type ScrollViewInstance,
  type TextInputProps,
} from 'react-native';

import { useKeyboardInset } from '@/lib/keyboard';
import { colors, minTouch, radius, spacing, type } from '@/theme/tokens';

/** Scrollable form page that stays clear of the keyboard, so every field can scroll above it. */
/** `muted` puts the page on the grey background, for pages made of cards. */
export function FormScreen({ children, muted }: { children: ReactNode; muted?: boolean }) {
  const ref = useRef<ScrollViewInstance>(null);
  const { keyboardHeight, onScroll } = useKeyboardInset((y) => ref.current?.scrollTo({ y, animated: true }));
  return (
    <KeyboardAvoidingView style={{ flex: 1 }} behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
      <ScrollView
        ref={ref}
        onScroll={onScroll}
        scrollEventThrottle={32}
        style={{ flex: 1, backgroundColor: muted ? colors.surfaceSecondary : colors.surfacePrimary }}
        contentContainerStyle={{ padding: spacing.xl, paddingTop: spacing.lg, paddingBottom: spacing.xl + keyboardHeight, gap: spacing.lg, flexGrow: 1 }}
        keyboardShouldPersistTaps="handled">
        {children}
      </ScrollView>
    </KeyboardAvoidingView>
  );
}

export function TextField({
  label,
  error,
  hint,
  prefix,
  ...input
}: TextInputProps & { label: string; error?: string | null; hint?: string; prefix?: string }) {
  const [focused, setFocused] = useState(false);
  // Passwords get a show/hide eye, so people typing on small keyboards can check what they typed.
  const [hidden, setHidden] = useState(true);
  const secure = !!input.secureTextEntry;
  const borderColor = error ? colors.error : focused ? colors.brandPrimary : colors.borderStrong;
  return (
    <View style={{ gap: spacing.xs + 2 }}>
      <Text style={styles.label}>{label}</Text>
      <View style={[styles.box, { borderColor }, input.multiline && { minHeight: 96, alignItems: 'flex-start' }]}>
        {prefix ? (
          <View style={styles.prefix}>
            <Text style={[type.body, { color: colors.textSecondary }]}>{prefix}</Text>
          </View>
        ) : null}
        <TextInput
          placeholderTextColor={colors.textSecondary}
          accessibilityLabel={label}
          {...input}
          secureTextEntry={secure && hidden}
          onFocus={(e) => {
            setFocused(true);
            input.onFocus?.(e);
          }}
          onBlur={(e) => {
            setFocused(false);
            input.onBlur?.(e);
          }}
          style={[styles.input, input.multiline && { minHeight: 92, textAlignVertical: 'top', paddingTop: spacing.md }]}
        />
        {secure ? (
          <Pressable
            accessibilityRole="button"
            accessibilityLabel={hidden ? 'Show password' : 'Hide password'}
            onPress={() => setHidden((h) => !h)}
            hitSlop={8}
            style={styles.eye}>
            <Ionicons name={hidden ? 'eye-outline' : 'eye-off-outline'} size={22} color={colors.textSecondary} />
          </Pressable>
        ) : null}
      </View>
      {error ? <Text style={styles.error}>{error}</Text> : hint ? <Text style={styles.hint}>{hint}</Text> : null}
    </View>
  );
}

export function FormError({ message }: { message: string | null }) {
  if (!message) return null;
  return (
    <View style={styles.banner} accessibilityLiveRegion="polite">
      <Text style={[type.body, { color: colors.error }]}>{message}</Text>
    </View>
  );
}

export function FormNotice({ message }: { message: string | null }) {
  if (!message) return null;
  return (
    <View style={[styles.banner, { backgroundColor: colors.infoSoft, borderColor: colors.infoSoft }]}>
      <Text style={[type.body, { color: colors.info }]}>{message}</Text>
    </View>
  );
}

export function LinkButton({ label, onPress }: { label: string; onPress: () => void }) {
  return (
    <Pressable accessibilityRole="link" onPress={onPress} style={styles.link} hitSlop={8}>
      <Text style={[type.body, { color: colors.brandPrimary, fontWeight: '600' }]}>{label}</Text>
    </Pressable>
  );
}

/** Single choice from a few options, shown as chips. */
export function ChoiceField<T extends string>({
  label,
  value,
  options,
  onChange,
}: {
  label: string;
  value: T;
  options: { value: T; label: string }[];
  onChange: (v: T) => void;
}) {
  return (
    <View style={{ gap: spacing.xs }}>
      <Text style={styles.label}>{label}</Text>
      <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm }}>
        {options.map((o) => {
          const selected = o.value === value;
          return (
            <Pressable
              key={o.value}
              accessibilityRole="radio"
              accessibilityState={{ selected }}
              onPress={() => onChange(o.value)}
              style={[styles.choice, selected && styles.choiceSelected]}>
              <Text style={[type.body, { color: selected ? colors.textOnBrand : colors.textPrimary }]}>
                {o.label}
              </Text>
            </Pressable>
          );
        })}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  label: { ...type.label, color: colors.textPrimary },
  box: {
    minHeight: minTouch + 4,
    flexDirection: 'row',
    alignItems: 'center',
    borderWidth: 1.5,
    borderRadius: radius.md,
    backgroundColor: colors.surfacePrimary,
  },
  input: {
    flex: 1,
    minHeight: minTouch,
    paddingHorizontal: 14,
    color: colors.textPrimary,
    ...type.body,
  },
  prefix: {
    paddingLeft: 14,
    paddingRight: spacing.sm,
    borderRightWidth: 1,
    borderRightColor: colors.border,
    marginRight: -4,
  },
  eye: { width: minTouch, height: minTouch, alignItems: 'center', justifyContent: 'center' },
  error: { ...type.caption, color: colors.error },
  hint: { ...type.caption, color: colors.textSecondary },
  banner: {
    padding: spacing.md,
    borderRadius: radius.md,
    borderWidth: 1,
    borderColor: colors.errorSoft,
    backgroundColor: colors.errorSoft,
  },
  link: { minHeight: minTouch, justifyContent: 'center', alignSelf: 'center' },
  choice: {
    minHeight: 40,
    paddingHorizontal: spacing.lg,
    borderRadius: 20,
    borderWidth: 1.5,
    borderColor: colors.borderStrong,
    backgroundColor: colors.surfacePrimary,
    justifyContent: 'center',
  },
  choiceSelected: { backgroundColor: colors.brandPrimary, borderColor: colors.brandPrimary },
});
