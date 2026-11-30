import { router, useLocalSearchParams } from 'expo-router';
import { useEffect, useState } from 'react';
import Ionicons from '@expo/vector-icons/Ionicons';
import { StyleSheet, Text, View } from 'react-native';

import { FormError, FormNotice, FormScreen, LinkButton, TextField } from '@/components/form';
import { CTAButton, SecondaryButton, StepProgress } from '@/components/ui';
import { useAuth } from '@/lib/auth';
import { friendlyError } from '@/lib/errors';
import { authRedirectUrl } from '@/lib/auth-link';
import { supabase } from '@/lib/supabase';
import { isOtp } from '@/lib/validation';
import { colors, radius, spacing, type } from '@/theme/tokens';

/** Seconds before another email can be requested (Supabase also rate-limits). */
const RESEND_WAIT = 60;

/**
 * "Check your email" after sign-up, an unconfirmed sign-in, or a password reset.
 * The email's link opens the app and signs in (auth-link.ts); a 6-digit code is the
 * fallback when the email template includes one, so it stays tucked away.
 */
export default function VerifyScreen() {
  const { email, kind } = useLocalSearchParams<{ email: string; kind: 'signup' | 'recovery' }>();
  const { setRecoveryPending } = useAuth();
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [showCode, setShowCode] = useState(false);
  const [wait, setWait] = useState(RESEND_WAIT);

  useEffect(() => {
    if (wait <= 0) return;
    const t = setTimeout(() => setWait((w) => w - 1), 1000);
    return () => clearTimeout(t);
  }, [wait]);

  async function onVerify() {
    if (!isOtp(code)) return setError('Enter the 6-digit code from the email.');
    setBusy(true);
    setError(null);
    // Keep the reset flow on the auth screens until a new password is chosen.
    if (kind === 'recovery') setRecoveryPending(true);
    const { error: e } = await supabase!.auth.verifyOtp({ email, token: code.trim(), type: kind });
    setBusy(false);
    if (e) {
      if (kind === 'recovery') setRecoveryPending(false);
      return setError(friendlyError(e));
    }
    if (kind === 'recovery') router.replace('/new-password');
    // For sign-up, the root layout opens the app once the session exists.
  }

  async function onResend() {
    if (wait > 0) return;
    setError(null);
    setWait(RESEND_WAIT);
    const { error: e } =
      kind === 'recovery'
        ? await supabase!.auth.resetPasswordForEmail(email, { redirectTo: authRedirectUrl() })
        : await supabase!.auth.resend({ type: 'signup', email, options: { emailRedirectTo: authRedirectUrl() } });
    if (e) return setError(friendlyError(e));
    setNotice('We sent a new email. It can take a minute to arrive; check spam too.');
  }

  const reset = kind === 'recovery';
  return (
    <FormScreen>
      {!reset && <StepProgress step={2} of={2} />}
      <View style={styles.icon}>
        <Ionicons name="mail-outline" size={40} color={colors.accentText} />
      </View>
      <View style={{ gap: spacing.sm }}>
        <Text style={styles.title} accessibilityRole="header">
          Check your email
        </Text>
        <Text style={styles.text}>
          We sent {reset ? 'a password reset link' : 'a link'} to{'\n'}
          <Text style={{ color: colors.textPrimary, fontWeight: '600' }}>{email}</Text>
          {'\n'}Open it on this phone and tap the link.{reset ? ' You can then choose a new password.' : ' The app opens and signs you in.'}
        </Text>
      </View>
      <FormNotice message={notice} />
      <FormError message={error} />
      <SecondaryButton label={wait > 0 ? `Resend email in ${wait}s` : 'Resend email'} onPress={onResend} />
      <View style={styles.tip}>
        <Text style={[type.label, { color: colors.textSecondary, fontWeight: '400' }]}>
          Not there? Look in <Text style={{ color: colors.textPrimary, fontWeight: '600' }}>Spam</Text> or{' '}
          <Text style={{ color: colors.textPrimary, fontWeight: '600' }}>Promotions</Text>. It can take a minute.
        </Text>
      </View>
      {showCode ? (
        <View style={{ gap: 12 }}>
          <TextField
            label="6-digit code from the email"
            value={code}
            onChangeText={(t) => setCode(t.replace(/\D/g, '').slice(0, 6))}
            keyboardType="number-pad"
            autoComplete="one-time-code"
            textContentType="oneTimeCode"
            maxLength={6}
            autoFocus
          />
          <CTAButton label={busy ? 'Checking…' : 'Verify code'} onPress={onVerify} disabled={busy} />
        </View>
      ) : null}
      <View style={{ flex: 1 }} />
      {!showCode && <LinkButton label="Email has a 6-digit code? Enter it" onPress={() => setShowCode(true)} />}
      {!reset && <LinkButton label="Confirmed on another device? Sign in" onPress={() => router.replace('/sign-in')} />}
      <LinkButton label="Wrong email? Change it" onPress={() => router.back()} />
    </FormScreen>
  );
}

const styles = StyleSheet.create({
  icon: {
    alignSelf: 'center',
    width: 88,
    height: 88,
    borderRadius: 44,
    backgroundColor: colors.accentSoft,
    alignItems: 'center',
    justifyContent: 'center',
    marginTop: spacing.lg,
  },
  title: { ...type.h1, fontSize: 26, lineHeight: 32, color: colors.textPrimary, textAlign: 'center' },
  text: { ...type.body, color: colors.textSecondary, textAlign: 'center' },
  tip: { padding: 14, borderRadius: radius.md, backgroundColor: colors.surfaceSecondary },
});
